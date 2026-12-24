#!/bin/sh
set -eu
action=${1:?usage: bounded-ui.sh action arguments...}
shift
exec /usr/bin/python3 - "${action}" "$@" << 'PY'
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

_, action, *arguments = sys.argv
program = 'osascript'
if arguments and (arguments[0] in (program, 'screencapture') or Path(arguments[0]).is_absolute()):
    program = arguments.pop(0)

def fail(message, status=1):
    for line in message.splitlines():
        print(f'{action}: {line}', file=sys.stderr)
    if action == 'accessibility' and any(code in message for code in ('-1719', '-25211', 'not allowed assistive')):
        print(f'{action}: Allow /usr/bin/{program} and /bin/sh in System Settings > Privacy & Security > Accessibility', file=sys.stderr)
    sys.exit(status)

script = shutil.which(program)
if not script:
    fail(f'{program} missing or not executable')
if not arguments and not Path(program).is_absolute():
    fail(f'{program} and arguments required')
if program == 'screencapture':
    arguments[-1] = str(Path(arguments[-1]).absolute())
job = """
result=${1:?missing UI status path}
shift
"$@"
status=$?
printf '%s\\n' "$status" > "$result"
exit "$status"
"""
try:
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        label = 'org.musescore.mslite.ui.' + root.name
        out, err, result = root / 'out', root / 'err', root / 'status'
        deadline = time.monotonic() + 15
        try:
            subprocess.run(['/bin/launchctl', 'submit', '-l', label, '-o', out, '-e', err,
                            '--', '/bin/sh', '-c', job, action, result, script, *arguments],
                           capture_output=True, timeout=15, check=True)
            while True:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    fail('UI timeout after 15 seconds', 124)
                if result.exists():
                    value = result.read_text()
                    if value.endswith('\n'):
                        break
                time.sleep(min(remaining, 0.05))
            status = int(value)
            output = out.read_text()
            errors = err.read_text()
            if status:
                fail(errors + output or f'UI failed with status {status}', status)
            for line in errors.splitlines():
                print(f'{action}: {line}', file=sys.stderr)
            sys.stdout.write(output)
        finally:
            subprocess.run(['/bin/launchctl', 'remove', label], check=True, capture_output=True, timeout=15)
except subprocess.TimeoutExpired:
    fail('launchctl timed out', 124)
except subprocess.CalledProcessError as error:
    fail(error.stderr.decode() or str(error), error.returncode)
except (OSError, ValueError) as error:
    fail(str(error))
PY
