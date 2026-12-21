"""Manage installed releases and launch the monitor."""
import json
import os
from pathlib import Path
import re
import runpy
import shutil
import subprocess
import sys
import zipfile

REPO = 'zch66883/quota-board'
FILES = ('VERSION', 'scripts/collector.py', 'scripts/monitor.py', 'scripts/updater.py')
TEMPFAIL = 75  # GitHub, Codex or a local prerequisite is unavailable. Retry later.


def version(value):
    if not re.fullmatch(r'(?:0|[1-9][0-9]{0,8})(?:\.(?:0|[1-9][0-9]{0,8})){2}', value):
        raise ValueError('Expected a stable X.Y.Z version')
    return tuple(map(int, value.split('.')))


def installed(path):
    return (path / 'VERSION').read_text(encoding='ascii').strip()


def latest(root):
    result = subprocess.run(
        [str(root / 'gh'), 'api', '--hostname', 'github.com', f'repos/{REPO}/releases/latest'],
        env=dict(os.environ, GH_PROMPT_DISABLED='1', GH_NO_UPDATE_NOTIFIER='1'),
        capture_output=True, check=True, timeout=5)
    release = json.loads(result.stdout)
    if release.get('draft') is not False or release.get('prerelease') is not False:
        raise ValueError('Not a published stable release')
    tag = release['tag_name']
    if not tag.startswith('v'):
        raise ValueError('Unexpected release tag')
    version(tag[1:])
    return tag[1:]


def download(target, stage):
    # Read only the listed files. Never extract paths supplied by an archive.
    version(target)
    archive = stage / 'source.zip'
    subprocess.run(['/usr/bin/curl', '-q', '-fsSL', '--proto', '=https', '--max-time', '25',
                    '--max-filesize', '8388608', '-o', str(archive),
                    f'https://codeload.github.com/{REPO}/zip/refs/tags/v{target}'],
                   check=True, timeout=30)
    with zipfile.ZipFile(archive) as bundle:
        top = {item.filename.split('/', 1)[0] for item in bundle.infolist()}
        if len(top) != 1:
            raise ValueError('Unexpected archive layout')
        prefix = top.pop()
        for name in FILES:
            entry = bundle.getinfo(f'{prefix}/{name}')
            if entry.file_size > 512 * 1024:
                raise ValueError('Unexpected release file size')
            (stage / Path(name).name).write_bytes(bundle.read(entry))
    archive.unlink()
    validate(stage, target)


def validate(path, target):
    version(target)
    if installed(path) != target:
        raise ValueError('VERSION differs from release tag')
    for name in ('collector.py', 'monitor.py', 'updater.py'):
        source = (path / name).read_bytes()
        if not source.strip():
            raise ValueError('Empty release file')
        compile(source, name, 'exec')


def sync(root, payload, status):
    env = dict(os.environ, QUOTA_ROOT=str(root), QUOTA_UPDATE_STATUS=status,
               QUOTA_SLOT=payload.name)
    # Bound a stuck process within the hourly launch interval.
    try:
        return subprocess.run([sys.executable, '-B', str(payload / 'monitor.py'), '--sync'],
                              env=env, timeout=55 * 60).returncode
    except subprocess.TimeoutExpired:
        return TEMPFAIL


def activate(root, reuse_updater=False):
    # Both renames stay on the same filesystem. Recover a missing current on next launch.
    current, backup = root / 'current', root / 'backup'
    if current.exists():
        if backup.exists():
            shutil.rmtree(backup)
        current.rename(backup)
    stage = root / 'staging'
    try:
        if reuse_updater:
            # Keep the original file active and the identical downloaded copy as an independent backup.
            os.link(backup / 'updater.py', stage / 'reuse')
            (stage / 'updater.py').replace(backup / 'updater.py')
            (stage / 'reuse').replace(stage / 'updater.py')
        stage.rename(current)
    except OSError:
        if backup.exists():
            backup.rename(current)
        raise


def try_release(root, target):
    stage = root / 'staging'
    stage.mkdir(mode=0o700)
    download(target, stage)
    candidate = stage / 'updater.py'
    unchanged = candidate.read_bytes() == (root / 'current' / 'updater.py').read_bytes()
    trial = sync
    if not unchanged:
        try:
            module = runpy.run_path(str(candidate))
            if not callable(module.get('run')) or not callable(module.get('sync')):
                raise ValueError('Missing updater entry point')
            trial = module['sync']
        except (Exception, SystemExit) as err:
            raise ValueError('Updater failed to load') from err
    # A successful trial is the actual report. Do not query Codex twice.
    code = trial(root, stage, 'ok')
    if code == TEMPFAIL:
        return False
    if code != 0:
        raise ValueError('Release crashed during its trial')
    report = json.loads((root / 'status.json').read_text())
    if not report.get('ok') or report.get('version') != target:
        raise ValueError('Trial did not report the expected version')
    activate(root, reuse_updater=unchanged)
    return True


def run(root):
    current = root / 'current'
    rejected = root / 'rejected-version'
    status = 'failed' if rejected.exists() else 'ok'
    target = None
    try:
        target = latest(root)
        newer = version(target) > version(installed(current))
        if newer and not (rejected.exists() and rejected.read_text().strip() == target):
            try:
                if try_release(root, target):
                    rejected.unlink(missing_ok=True)
                    return 0
                status = 'pending'
            except (SyntaxError, ValueError, KeyError):
                rejected.write_text(target)
                status = 'failed'
    except Exception as err:
        # A failed release check must not interrupt quota reporting.
        print('Release check/update:', type(err).__name__, file=sys.stderr)
        if target:
            status = 'failed'
    finally:
        if (root / 'staging').exists():
            shutil.rmtree(root / 'staging', ignore_errors=True)

    return sync(root, current, status)
