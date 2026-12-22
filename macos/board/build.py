"""Build the local board reader. No network, Apple access or key generation."""
import platform
from pathlib import Path
import subprocess

base = Path(__file__).resolve().parent
out = base / 'Build'
out.mkdir(exist_ok=True)
meter = base.parent / 'meter' / 'Sources'
common = [meter/name for name in ('Store.swift', 'Billing.swift', 'Recognition.swift')]
common.extend(sorted((base.parent/'shared').glob('*.swift')))
command = ['swiftc', '-O', '-target', platform.machine()+'-apple-macos14.0',
           '-module-cache-path', out/'cache', *common, base/'Receiver.swift',
           base/'main.swift', '-o', out/'board']
subprocess.run(command, check=True)
subprocess.run(['codesign', '--force', '--sign', '-', '--options', 'runtime', out/'board'], check=True)
subprocess.run(['codesign', '--verify', '--strict', out/'board'], check=True)
