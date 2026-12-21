"""Fixed launchd entry point. Load the active updater under the existing lock."""
import fcntl
import os
from pathlib import Path
import runpy
import shutil
import sys

ROOT = Path(__file__).resolve().parent


def recover(root):
    # A release switch can be interrupted between two directory renames.
    if not (root / 'current').exists() and (root / 'backup').exists():
        (root / 'backup').rename(root / 'current')
    if (root / 'staging').exists():
        shutil.rmtree(root / 'staging', ignore_errors=True)


def launch(root):
    recover(root)
    current, backup = root / 'current', root / 'backup'
    try:
        code = runpy.run_path(str(current / 'updater.py'))['run'](root)
    except (Exception, SystemExit) as err:
        print('Updater failed:', type(err).__name__, file=sys.stderr)
        code = 1
    # A transient network or login failure must not trigger a rollback.
    if code in (0, 75) or not (backup / 'updater.py').is_file():
        return code
    previous = runpy.run_path(str(backup / 'updater.py'))
    if previous['sync'](root, backup, 'failed') != 0:
        return code
    (root / 'rejected-version').write_text((current / 'VERSION').read_text().strip())
    recover(root)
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
        return launch(ROOT)


if __name__ == '__main__':
    sys.exit(main())
