"""No network, real LaunchAgent, Codex account or public Issue is used."""
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO/'scripts'))
import launcher
import monitor
import setup_mac as setup
import updater as up


def executable(path, script):
    path.write_text('#!' + sys.executable + '\n' + script)
    path.chmod(0o700)


class Updates(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = root = Path(temp.name)
        self.current = root/'current'
        self.current.mkdir()
        for name in up.FILES:
            shutil.copyfile(REPO/name, self.current/Path(name).name)
        (self.current/'VERSION').write_text('1.0.0')
        (root/'public.json').write_text(json.dumps(dict(repo=up.REPO, issue=123, login='test')))
        self.env = patch.dict(os.environ, CODEX_BIN=str(root/'codex'))
        self.env.start()
        self.addCleanup(self.env.stop)
        executable(root/'codex', '''
import sys, json
for line in sys.stdin:
    msg = json.loads(line)
    if 'id' not in msg: continue
    data = {'rateLimits':{'planType':'plus','primary':{'usedPercent':20,'windowDurationMins':300}}}
    print(json.dumps({'id':msg['id'],'result':data}),flush=True)
''')
        executable(root/'gh', '''
import sys,json,pathlib
root=pathlib.Path(__file__).parent
if sys.argv[-1].endswith('/releases/latest'):
    print((root/'release').read_text())
else:
    assert 'PATCH' in sys.argv and 'repos/zch66883/quota-board/issues/123' in sys.argv
    with (root/'reports').open('a') as stream:
        print(json.load(sys.stdin)['body'],file=stream)
    print('{}')
''')
        self.release('1.1.0')

    def release(self, version, **changes):
        data = dict(tag_name='v'+version, prerelease=False, draft=False)
        (self.root/'release').write_text(json.dumps({**data, **changes}))

    def download(self, target, stage):
        for name in up.FILES:
            shutil.copyfile(REPO/name, stage/Path(name).name)
        (stage/'VERSION').write_text(target)

    def report(self):
        return json.loads((self.root/'reports').read_text().splitlines()[-1])

    def test_success_skips_versions_and_rotates_one_backup(self):
        with patch.object(up,'download',self.download):
            for old,new in [('1.0.0','1.1.0'),('1.1.0','1.10.0'),('1.10.0','2.0.0')]:
                self.release(new)
                self.assertEqual(up.run(self.root),0)
                self.assertEqual(up.installed(self.current),new)
                self.assertEqual(up.installed(self.root/'backup'),old)
                self.assertFalse((self.root/'staging').exists())
                self.assertEqual(self.report()['version'],new)
                self.assertEqual(self.report()['updateStatus'],'ok')
        self.assertEqual(len((self.root/'reports').read_text().splitlines()),3)
        self.assertEqual(json.loads((self.root/'public.json').read_text())['issue'],123)

    def test_unchanged_downgrade_draft_prerelease_and_missing_release(self):
        with patch.object(up,'download') as download:
            for v,opts in [('1.0.0',{}),('0.9.9',{}),('2.0.0',dict(draft=True)),
                           ('2.0.0',dict(prerelease=True)),('2.0.0-beta.1',{})]:
                self.release(v,**opts)
                self.assertEqual(up.run(self.root),0)
            (self.root/'release').unlink()
            self.assertEqual(up.run(self.root),0)
            download.assert_not_called()
        self.assertEqual(self.report()['version'],'1.0.0')

    def test_bad_trial_quarantined_until_next_release(self):
        def broken(target,stage):
            self.download(target,stage)
            (stage/'monitor.py').write_text('raise SystemExit(1)')
        with patch.object(up,'download',side_effect=broken) as download:
            self.assertEqual(up.run(self.root),0)
            self.assertEqual(up.run(self.root),0)
            download.assert_called_once()
            self.assertEqual(self.report()['updateStatus'],'failed')
            self.assertEqual(up.installed(self.current),'1.0.0')
        self.release('1.1.1')
        with patch.object(up,'download',self.download):
            self.assertEqual(up.run(self.root),0)
        self.assertEqual(self.report()['version'],'1.1.1')
        self.assertFalse((self.root/'rejected-version').exists())

    def test_transient_failure_does_not_blacklist_or_rollback(self):
        with patch.object(up,'download',self.download),patch.object(up,'sync',side_effect=[75,0]):
            self.assertEqual(up.run(self.root),0)
        self.assertEqual(up.installed(self.current),'1.0.0')
        self.assertFalse((self.root/'rejected-version').exists())
        with patch.object(up,'download',self.download):
            self.assertEqual(up.run(self.root),0)
        with patch.object(up,'sync',return_value=75):
            self.assertEqual(up.run(self.root),75)
        self.assertEqual(up.installed(self.current),'1.1.0')

    def test_late_failure_uses_backup_and_does_not_retry_broken_release(self):
        with patch.object(up,'download',self.download):
            self.assertEqual(up.run(self.root),0)
            (self.current/'monitor.py').write_text('raise SystemExit(1)')
            self.assertEqual(launcher.launch(self.root),0)
        self.assertEqual(up.installed(self.current),'1.0.0')
        self.assertEqual(self.report()['updateStatus'],'failed')
        self.assertEqual((self.root/'rejected-version').read_text(),'1.1.0')

    def test_interrupted_swap_and_download_failure(self):
        self.current.rename(self.root/'backup')
        (self.root/'staging').mkdir()
        launcher.recover(self.root)
        with patch.object(up,'download',side_effect=OSError):
            self.assertEqual(up.run(self.root),0)
        self.assertEqual(up.installed(self.current),'1.0.0')
        self.assertFalse((self.root/'staging').exists())
        self.assertEqual(self.report()['updateStatus'],'failed')

    def test_zip_allowlist_version_and_syntax(self):
        stage = self.root/'staging'
        stage.mkdir()
        def archive(version,code):
            with zipfile.ZipFile(stage/'source.zip','w') as z:
                for name,value in [('VERSION',version),('scripts/monitor.py',code),
                                   ('scripts/collector.py','pass'),('scripts/updater.py','pass'),('../public.json','bad')]:
                    z.writestr('quota-board-1.1.0/'+name,value)
        with patch.object(subprocess,'run'):
            archive('1.1.0','pass')
            up.download('1.1.0',stage)
            self.assertEqual(sorted(p.name for p in stage.iterdir()),['VERSION','collector.py','monitor.py','updater.py'])
            archive('1.2.0','pass')
            with self.assertRaises(ValueError):
                up.download('1.1.0',stage)
            archive('1.1.0','if')
            with self.assertRaises(SyntaxError):
                up.download('1.1.0',stage)

    def test_legacy_migration_preserves_issue_and_one_hour_job(self):
        self.current.rename(self.root/'old')
        plist = self.root/'agent.plist'
        (self.root/'monitor.py').write_text('pass')
        plist.write_bytes(plistlib.dumps(dict(Label=setup.LABEL,StartInterval=300,
            ProgramArguments=['python3',str(self.root/'monitor.py'),'--sync'])))
        before = (self.root/'public.json').read_bytes()
        with patch.multiple(setup,ROOT=self.root,PLIST=plist),patch.object(subprocess,'run') as launch:
            launch.return_value.returncode=0
            setup.update()
        self.assertEqual((self.root/'public.json').read_bytes(),before)
        self.assertEqual(up.installed(self.current),setup.VERSION)
        config=plistlib.loads(plist.read_bytes())
        self.assertEqual(config['ProgramArguments'][-1],str(self.root/'launcher.py'))
        self.assertEqual(config['StartInterval'],3600)
        self.assertTrue(config['RunAtLoad'])
        self.assertEqual([c.args[0][1] for c in launch.call_args_list],['print','bootout','bootstrap'])

    def test_new_install_and_registration_use_same_binding(self):
        root = self.root/'new'
        repo = dict(private=False, visibility='public', full_name=up.REPO,
                    has_issues=True, permissions={'push':True})
        login = {'login':'test'}
        with patch.multiple(setup, ROOT=root, PLIST=self.root/'new.plist'), \
                patch.object(setup,'api',side_effect=[login,repo,login,repo,{'number':7,'html_url':'test'}]) as api, \
                patch.object(setup,'read_limits',return_value={'plan':'free','windows':[]}):
            setup.install(up.REPO,'test',str(self.root/'gh'))
            setup.register()
            with self.assertRaises(SystemExit):
                setup.register()
            self.assertEqual(api.call_count,5)
        binding=json.loads((root/'public.json').read_text())
        self.assertEqual(binding['issue'],7)
        self.assertEqual(binding['published']['version'],setup.VERSION)
        self.assertEqual(up.installed(root/'current'),setup.VERSION)
        self.assertTrue((root/'launcher.py').exists())
        self.assertTrue((root/'current/updater.py').exists())

    def test_launch_failure_restores_old_job(self):
        plist=self.root/'agent.plist'
        old=plistlib.dumps(dict(Label=setup.LABEL,ProgramArguments=[str(self.root/'monitor.py')]))
        plist.write_bytes(old)
        ok=subprocess.CompletedProcess([],0)
        with patch.multiple(setup,ROOT=self.root,PLIST=plist), \
                patch.object(subprocess,'run',side_effect=[ok,ok,subprocess.CalledProcessError(1,'bootstrap'),ok]):
            with self.assertRaises(subprocess.CalledProcessError):
                setup.reload_agent()
        self.assertEqual(plist.read_bytes(),old)

    def test_overlapping_invocations_skip_second_run(self):
        import fcntl
        with (self.root/'monitor.lock').open('a') as lock, patch.object(launcher,'ROOT',self.root), \
                patch.object(launcher,'launch') as run,patch.object(os,'umask'):
            fcntl.flock(lock, fcntl.LOCK_EX)
            self.assertEqual(launcher.main(),0)
            run.assert_not_called()

    def test_monitor_retries_only_the_active_sync_once(self):
        for slot,sync,first,retry in [('current',True,75,True),('current',True,1,True),
                                     ('current',True,0,False),('current',False,1,False),
                                     ('staging',True,75,False),('backup',True,1,False),
                                     ('',True,75,False)]:
            args=['monitor.py','--sync'] if sync else ['monitor.py']
            with self.subTest(slot=slot,sync=sync,first=first), patch.dict(os.environ,QUOTA_SLOT=slot), \
                    patch.object(sys,'argv',args),patch.object(os,'umask'), \
                    patch.object(monitor,'attempt',side_effect=[first,75]) as attempt, \
                    patch.object(monitor,'time') as clock:
                self.assertEqual(monitor.main(),75 if retry else first)
                self.assertEqual(attempt.call_count,2 if retry else 1)
                if retry:
                    clock.sleep.assert_called_once_with(1800)
                else:
                    clock.sleep.assert_not_called()

    def test_launcher_starts_monitor_once_and_allows_delayed_retry(self):
        self.release('1.0.0')
        with patch.object(up,'latest',return_value='1.0.0') as latest, \
                patch.object(subprocess,'run',return_value=subprocess.CompletedProcess([],75)) as launch:
            self.assertEqual(up.run(self.root),75)
            latest.assert_called_once_with(self.root)
            launch.assert_called_once()
            self.assertEqual(launch.call_args.kwargs['env']['QUOTA_SLOT'],'current')
            self.assertGreater(launch.call_args.kwargs['timeout'],1800 + 2 * 110)

    def test_ordinary_release_keeps_updater(self):
        inode = (self.current/'updater.py').stat().st_ino
        with patch.object(up,'download',self.download):
            self.assertEqual(up.run(self.root),0)
        self.assertEqual((self.current/'updater.py').stat().st_ino,inode)
        self.assertFalse((self.current/'updater.py').samefile(self.root/'backup/updater.py'))
        self.assertEqual(up.installed(self.current),'1.1.0')

    def test_changed_updater_runs_next_time_and_can_roll_back(self):
        def changed(target,stage):
            self.download(target,stage)
            with (stage/'updater.py').open('a') as f:
                f.write("\noriginal=run\ndef run(root):\n    (root/'changed').touch()\n    return original(root)\n")
        with patch.object(up,'download',changed):
            self.assertEqual(up.run(self.root),0)
        self.assertFalse((self.root/'changed').exists())
        self.assertEqual(launcher.launch(self.root),0)
        self.assertTrue((self.root/'changed').exists())
        (self.current/'updater.py').write_text("raise RuntimeError('failed to start')")
        self.assertEqual(launcher.launch(self.root),0)
        self.assertEqual(up.installed(self.current),'1.0.0')
        self.assertEqual(self.report()['updateStatus'],'failed')
        self.assertEqual((self.root/'rejected-version').read_text(),'1.1.0')
        self.assertEqual(launcher.launch(self.root),0)

    def test_invalid_updater_cannot_replace_the_current_one(self):
        def broken(target,stage):
            self.download(target,stage)
            (stage/'updater.py').write_text('raise SystemExit(1)')
        with patch.object(up,'download',broken):
            self.assertEqual(up.run(self.root),0)
        self.assertEqual(up.installed(self.current),'1.0.0')
        self.assertEqual(self.report()['updateStatus'],'failed')
        self.assertFalse((self.root/'staging').exists())
