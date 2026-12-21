"""Run the hourly check and sync, with one delayed retry if the task fails."""
import fcntl
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time
import zipfile

ROOT = Path(__file__).resolve().parent
REPO = 'zch66883/quota-board'
FILES = ('VERSION', 'scripts/collector.py', 'scripts/monitor.py')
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
    # Read only the three named files. Never extract paths supplied by an archive.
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
    for name in ('collector.py', 'monitor.py'):
        source = (path / name).read_bytes()
        if not source.strip():
            raise ValueError('Empty release file')
        compile(source, name, 'exec')


def sync(root, payload, status):
    env = dict(os.environ, QUOTA_ROOT=str(root), QUOTA_UPDATE_STATUS=status)
    try:
        return subprocess.run([sys.executable, '-B', str(payload / 'monitor.py'), '--sync'],
                              env=env, timeout=110).returncode
    except subprocess.TimeoutExpired:
        return TEMPFAIL


def activate(root):
    # Both renames stay on the same filesystem. Recover a missing current on next launch.
    current, backup = root / 'current', root / 'backup'
    if current.exists():
        if backup.exists():
            shutil.rmtree(backup)
        current.rename(backup)
    try:
        (root / 'staging').rename(current)
    except OSError:
        if backup.exists():
            backup.rename(current)
        raise


def recover(root):
    if not (root / 'current').exists() and (root / 'backup').exists():
        (root / 'backup').rename(root / 'current')
    if (root / 'staging').exists():
        shutil.rmtree(root / 'staging', ignore_errors=True)


def try_release(root, target):
    stage = root / 'staging'
    stage.mkdir(mode=0o700)
    download(target, stage)
    # A successful trial is the actual report. Do not query Codex twice.
    code = sync(root, stage, 'ok')
    if code == TEMPFAIL:
        return False
    if code != 0:
        raise ValueError('Release crashed during its trial')
    report = json.loads((root / 'status.json').read_text())
    if not report.get('ok') or report.get('version') != target:
        raise ValueError('Trial did not report the expected version')
    activate(root)
    return True


def run(root):
    current, backup = root / 'current', root / 'backup'
    rejected = root / 'rejected-version'
    recover(root)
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

    code = sync(root, current, status)
    if code in (0, TEMPFAIL) or not backup.exists():
        return code
    # Recover from faults that only appear on a later run, not service outages.
    if sync(root, backup, 'failed') != 0:
        return code
    rejected.write_text(installed(current))
    current.rename(root / 'staging')
    recover(root)
    return 0


def main():
    os.umask(0o077)
    with (ROOT / 'monitor.lock').open('a') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return 0
        try:
            if run(ROOT) == 0:
                return 0
        except Exception as err:
            print('Quota task failed:', type(err).__name__, file=sys.stderr)
        # Keep the same lock and launchd schedule. Never retry the retry.
        time.sleep(30 * 60)
        return run(ROOT)


if __name__ == '__main__':
    sys.exit(main())
