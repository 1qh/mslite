#!/bin/sh
set -eu
exec /usr/bin/python3 - "$0" << 'PY'
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

_, script = sys.argv
tools = Path(script).resolve().parent
output = tools.parent / '.build' / 'ui-tools'
compiler = shutil.which('swiftc')
if not compiler:
    sys.exit('build-ui: swiftc missing from PATH')
deadline = time.monotonic() + 180
try:
    output.mkdir(parents=True, exist_ok=True)
    for target in output.iterdir():
        if target.is_file() and not (tools / f'{target.name}.swift').is_file():
            target.unlink()
    for source in sorted(tools.glob('*.swift')):
        target = output / source.stem
        if shutil.which(str(target)) and target.stat().st_mtime_ns >= source.stat().st_mtime_ns:
            continue
        with tempfile.TemporaryDirectory(dir=output) as folder:
            binary = Path(folder) / source.stem
            subprocess.run([compiler, '-O', source, '-o', binary], check=True, timeout=deadline - time.monotonic())
            binary.replace(target)
except subprocess.TimeoutExpired:
    sys.exit(f'build-ui: swiftc timed out after 180 seconds compiling {source.name}')
except (OSError, subprocess.CalledProcessError) as error:
    sys.exit(f'build-ui: swiftc failed: {error}')
PY
