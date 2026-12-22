#!/bin/sh
set -eu
action=${1:?usage: bounded-ui.sh action arguments...}
shift
exec /usr/bin/python3 - "${action}" "$@" << 'PY'
import subprocess
import sys

if len(sys.argv) < 3:
    sys.exit('usage: bounded UI action arguments...')
action = sys.argv[1]
try:
    subprocess.run(['osascript', *sys.argv[2:]], stdin=subprocess.DEVNULL, timeout=15, check=True)
except subprocess.TimeoutExpired:
    sys.exit(f'{action}: UI timeout after 15 seconds')
except (OSError, subprocess.CalledProcessError) as error:
    sys.exit(f'{action}: UI failed: {error}')
PY
