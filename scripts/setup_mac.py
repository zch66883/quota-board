"""Prepare or start one macOS LaunchAgent for a confirmed GitHub account."""
import argparse
import fcntl
import json
import os
from pathlib import Path
import platform
import plistlib
import time
import shutil
import subprocess
import sys
import tempfile
import launcher
import updater
from monitor import VERSION, api, write_json, computer_name, public_data
from collector import codex_command, read_limits

LABEL='local.chatgpt.quota-monitor'
ROOT=Path.home()/'Library'/'Application Support'/'ChatGPTQuotaMonitor'
PLIST=Path.home()/'Library'/'LaunchAgents'/(LABEL+'.plist')
SRC=Path(__file__).resolve().parent
UID='gui/'+str(os.getuid())

def agent(root):
    # launchd does not load the user's shell startup files.
    codex = shutil.which(codex_command())
    if not codex:
        sys.exit('Codex CLI not found. Check CODEX_BIN.')
    codex = os.path.abspath(codex)
    search_path = os.path.dirname(codex) + ':/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin'
    return {'Label':LABEL,'ProgramArguments':[sys.executable,'-B',str(root/'launcher.py')],
            'WorkingDirectory':str(root),'RunAtLoad':True,'StartInterval':3600,
            'ProcessType':'Background','LimitLoadToSessionType':'Aqua','ExitTimeOut':12,
            'EnvironmentVariables':{'PATH':search_path,'CODEX_BIN':codex,
                                    'LANG':'en_US.UTF-8','GH_PROMPT_DISABLED':'1','GH_NO_UPDATE_NOTIFIER':'1'}}

def install(repo, user, gh):
    if repo != updater.REPO or not gh or not user:
        sys.exit('Specify --repo owner/repo and --login USER. Install gh or supply --gh /path/to/gh.')
    if api(gh,'user')['login'].casefold()!=user.casefold():
        sys.exit('Wrong GitHub account')
    info=api(gh,'repos/'+repo)
    if info.get('private')!=False or info.get('visibility')!='public' or info['full_name'].casefold()!=repo.casefold() or not info.get('has_issues'):
        sys.exit('Public repository with Issues required')
    if not info.get('permissions', {}).get('push'):
        sys.exit('Dashboard write access is required.')
    if PLIST.exists() or ROOT.exists():
        sys.exit('Monitor is already staged. No files changed.')
    ROOT.mkdir(mode=0o700,parents=True)
    stage_files()
    shutil.copy2(gh,ROOT/'gh')
    write_json(ROOT/'public.json',{'repo':repo,'login':user})
    print('Local files prepared. Run register once to publish this device.')

def register():
    path = ROOT/'public.json'
    board = json.loads(path.read_text())
    if board.get('issue'):
        sys.exit('Already registered. No new issue created.')
    gh, repo = str(ROOT/'gh'), board['repo']
    if api(gh,'user')['login'].casefold() != board['login'].casefold():
        sys.exit('Wrong GitHub account')
    if not api(gh,'repos/'+repo)['permissions'].get('push'):
        sys.exit('Dashboard write access is required.')
    limits = read_limits(codex_command())
    data = public_data(computer_name(), **limits)
    sent = int(time.time())
    body = json.dumps({**data,'reportedAt':sent},ensure_ascii=False,separators=(',',':'))
    item = api(gh,'repos/'+repo+'/issues','POST',
               {'title':data['name'],'body':body,'labels':['quota']})
    board.update(issue=item['number'], published=data, lastReport=sent)
    write_json(path,board)
    print(item['html_url'])

def stage_files():
    stage = ROOT/'staging'
    stage.mkdir(mode=0o700)
    for name in updater.FILES:
        shutil.copyfile(SRC.parent/name, stage/Path(name).name)
    updater.validate(stage, VERSION)
    # Include the previous standalone updater in the first rollback copy.
    if (ROOT/'current').is_dir() and not (ROOT/'current/updater.py').exists() and (ROOT/'updater.py').is_file():
        shutil.copyfile(ROOT/'updater.py', ROOT/'current/updater.py')
    temp = ROOT/'launcher.py.new'
    shutil.copyfile(SRC/'launcher.py', temp)
    temp.replace(ROOT/'launcher.py')
    updater.activate(ROOT)
    (ROOT/'rejected-version').unlink(missing_ok=True)


def reload_agent():
    """Reload this installation while preserving its binding."""
    config = agent(ROOT)
    previous = PLIST.read_bytes() if PLIST.exists() else None
    if previous is not None:
        old = plistlib.loads(previous)
        if old.get('Label') != LABEL or not set(old.get('ProgramArguments', [])) & {
                str(ROOT/'monitor.py'), str(ROOT/'updater.py'), str(ROOT/'launcher.py')}:
            sys.exit('Existing LaunchAgent belongs to another installation.')
    PLIST.parent.mkdir(parents=True, exist_ok=True)
    temp = PLIST.with_suffix('.new')
    temp.write_bytes(plistlib.dumps(config))
    job = UID+'/'+LABEL
    loaded = subprocess.run(['/bin/launchctl','print',job],capture_output=True).returncode == 0
    if loaded:
        subprocess.run(['/bin/launchctl','bootout',job],check=True)
    try:
        temp.replace(PLIST)
        subprocess.run(['/bin/launchctl','bootstrap',UID,str(PLIST)],check=True)
    except Exception:
        if previous is None:
            PLIST.unlink(missing_ok=True)
        else:
            PLIST.write_bytes(previous)
            if loaded:
                subprocess.run(['/bin/launchctl','bootstrap',UID,str(PLIST)],check=True)
        raise


def update():
    """One-time migration or explicit repair. Never register a second Issue."""
    path = ROOT/'public.json'
    if not path.is_file():
        sys.exit('No registered device found.')
    board = json.loads(path.read_text())
    if board.get('repo') != updater.REPO or not board.get('issue'):
        sys.exit('Unexpected repo or missing Issue.')
    with (ROOT/'monitor.lock').open('a') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            sys.exit('A sync is running. Retry once it finishes.')
        launcher.recover(ROOT)
        if (ROOT/'current').exists() and updater.version(updater.installed(ROOT/'current')) > updater.version(VERSION):
            sys.exit('Refusing to downgrade the installed scripts.')
        stage_files()
    reload_agent()
    # Legacy files are no longer referenced after launchd has accepted the new job.
    for name in ('collector.py', 'monitor.py', 'updater.py'):
        (ROOT/name).unlink(missing_ok=True)
    print('LaunchAgent loaded. Check status.json for the first report.')


def start():
    if PLIST.exists():
        sys.exit('Existing launch agent. No files changed.')
    if not (ROOT/'public.json').is_file() or not json.loads((ROOT/'public.json').read_text()).get('issue'):
        sys.exit('Register this device first.')
    reload_agent()

def install_board():
    """Install an explicitly requested local viewer, without changing the LaunchAgent."""
    if platform.system() != 'Darwin' or int(platform.mac_ver()[0].split('.')[0]) < 14:
        sys.exit('余额与续费需要 macOS 14 或更新版本。')
    binding = ROOT/'public.json'
    if not binding.is_file():
        sys.exit('请先注册本机额度 Issue。')
    data = json.loads(binding.read_text())
    if data.get('repo') != updater.REPO or not data.get('issue') or not data.get('login'):
        sys.exit('请先核实当前设备的仓库和 Issue 绑定。')
    board = SRC.parent/'macos/board'
    target = ROOT/'Renewals'
    if target.is_symlink():
        sys.exit('无法使用符号链接作为看板安装目录。')
    target.mkdir(mode=0o700, exist_ok=True)
    target.chmod(0o700)
    subprocess.run([sys.executable, '-B', board/'build.py'], check=True)
    with tempfile.TemporaryDirectory(dir=target) as work:
        for source, mode in [(SRC.parent/'index.html', 0o600), (board/'看板.command', 0o700),
                             (board/'Build/board', 0o700)]:
            stage = Path(work)/source.name
            shutil.copyfile(source, stage)
            stage.chmod(mode)
            stage.replace(target/source.name)
    print('已安装本机看板。', target/'看板.command')
    return target

def install_renewals():
    """The native reader is never installed or silently replaced by the hourly updater."""
    install_board()
    meter = SRC.parent/'macos/meter'
    app = Path.home()/'Applications/额度与续费.app'
    if app.exists() or app.is_symlink():
        sys.exit('已保留现有应用及系统授权。请直接打开原「额度与续费」。')
    app.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    subprocess.run([sys.executable, '-B', meter/'build.py'], check=True)
    with tempfile.TemporaryDirectory(dir=app.parent) as directory:
        staging = Path(directory)/app.name
        shutil.copytree(meter/'Build'/app.name, staging)
        subprocess.run(['/usr/bin/codesign', '--verify', '--strict', staging], check=True)
        staging.rename(app)
    subprocess.run(['/usr/bin/open', app], check=True)
    print('请在本机允许辅助功能和通知。共享默认关闭。')

if __name__=='__main__':
    os.umask(0o077)
    p=argparse.ArgumentParser()
    p.add_argument('mode',choices=['install','register','start','update','test-plist',
                                   'renewals','board','stop-sharing'])
    p.add_argument('--gh',default=shutil.which('gh'))
    p.add_argument('--repo',default='')
    p.add_argument('--login',default='')
    a=p.parse_args()
    if a.mode=='install':
        install(a.repo,a.login,a.gh)
    elif a.mode=='register':
        register()
    elif a.mode=='update':
        update()
    elif a.mode=='start':
        start()
    elif a.mode=='renewals':
        install_renewals()
    elif a.mode=='board':
        install_board()
    elif a.mode=='stop-sharing':
        (ROOT/'Renewals/share.json').unlink(missing_ok=True)
        print('已关闭共享。下一次成功上报会从当前 Issue 正文移除密文。')
    elif a.mode=='test-plist':
        sys.stdout.buffer.write(plistlib.dumps(agent(ROOT)))
