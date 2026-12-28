#!/bin/sh
set -eu
[ "$#" -le 1 ] || {
  echo 'usage: quit-status-test.sh [source root]' >&2
  exit 2
}
script_dir=$(dirname -- "$0")
HERE=$(CDPATH='' cd -- "${script_dir}/.." && pwd)
SOURCE=${1:-${HERE}}
python3 - "${SOURCE}" << 'PY'
import pathlib
import re
import subprocess
import sys

if len(sys.argv) != 2:
    sys.exit('usage: quit-status-test.sh <source root>')
root = pathlib.Path(sys.argv[1]).resolve()
known = {
    "net-check.sh", "window-check.sh", "tools/drive-play.sh", "tools/navigator-click.sh",
    "tools/menu-title.sh", "tools/close-reopen.sh", "tools/fresh-launch.sh",
    "tools/keyboard-check.sh", "tools/isolation-check.sh",
    "tools/quit-on-exit.sh",
}
seen = set()
# tracked and untracked-but-not-ignored scripts: new callers count, gitignored scratch never does
listed = subprocess.run(["git", "-C", str(root), "ls-files", "-co", "--exclude-standard", "-z", "--", "*.sh"],
                        capture_output=True, check=True).stdout.decode().split("\0")
for relative in filter(None, listed):
    path = root / relative
    if not path.is_file():
        continue
    if re.search(r"(?m)^[^#\n]*\bsh\s+[^\n]*quit-app\.sh", path.read_text()):
        seen.add(relative)
unknown = sorted(seen - known)
if unknown:
    sys.stderr.write(f"unclassified quit callers: {len(unknown)}; add a refusal fixture: {unknown[:5]}\n")
    raise SystemExit(1)
if not seen:
    raise SystemExit("quit caller scan found no positive control")
print(f"quit caller inventory: {len(seen)}")
PY
WORK=$(mktemp -d)
FIXTURE_PIDS="${WORK}/pids"
export FIXTURE_PIDS
touch "${FIXTURE_PIDS}"
cleanup() {
  result=${1:?cleanup status required}
  trap - EXIT
  while IFS= read -r pid; do
    if kill -0 "${pid}" 2> /dev/null; then
      if ! kill "${pid}" 2> /dev/null; then
        if kill -0 "${pid}" 2> /dev/null; then result=1; fi
      fi
    fi
  done < "${FIXTURE_PIDS}"
  rm -rf "${WORK}" || result=$?
  exit "${result}"
}
trap 'cleanup "$?"' EXIT
mkdir -p "${WORK}/tools" "${WORK}/bin" "${WORK}/.venv/bin" "${WORK}/App.app/Contents/MacOS"
cp "${SOURCE}/tools/bounded-ui.sh" "${WORK}/tools/"
cp "${SOURCE}/tools/quit-on-exit.sh" "${WORK}/tools/"
for script in drive-play navigator-click menu-title close-reopen; do
  cp "${SOURCE}/tools/${script}.sh" "${WORK}/tools/"
done
cat > "${WORK}/App.app/Contents/MacOS/mscore" << 'EOF'
#!/bin/sh
set -eu
mkdir -p "${HOME}/mslite"
printf '%s\n' "$$" >> "${FIXTURE_PIDS}"
exec /bin/sleep 60
EOF
cat > "${WORK}/quit-app.sh" << 'EOF'
#!/bin/sh
set -eu
kill "${1:?pid required}"
exit 3
EOF
mkdir -p "${WORK}/.build/ui-tools"
cat > "${WORK}/.build/ui-tools/windows" << 'EOF'
#!/bin/sh
set -eu
FIXTURE_PIDS="$(dirname -- "$0")/../../pids"
case "$0" in
  */windows)
    now=$(date +%s)
    deadline=$((now + 3))
    while :; do
      ready=$(awk -v pid="${1:?pid required}" '$0 == pid {found=1} END {print found+0}' "${FIXTURE_PIDS}")
      [ "${ready}" -eq 0 ] || break
      now=$(date +%s)
      [ "${now}" -le "${deadline}" ] || {
        echo 'fixture process did not start within 3 seconds' >&2
        exit 1
      }
      /bin/sleep 0.01
    done
    printf '%s\n' 'layer 0 1200x800 onscreen=true alpha=1 id=101 at=0,0' 'layer 3 400x200 onscreen=true alpha=1 id=102 at=0,0'
    ;;
  */onscreen) ;;
  *) exit 2 ;;
esac
EOF
cp "${WORK}/.build/ui-tools/windows" "${WORK}/.build/ui-tools/onscreen"
chmod +x "${WORK}/.build/ui-tools/"*
code=0
sh -c 'HERE=$1; . "${HERE}/tools/quit-on-exit.sh"; /bin/sleep 60 & PID=$!; exit 1' sh "${WORK}" || code=$?
[ "${code}" -eq 3 ] || {
  echo "exit cleanup returned ${code}, expected 3" >&2
  exit 1
}
cat > "${WORK}/bin/osascript" << 'EOF'
#!/bin/sh
set -eu
case "$*" in
  *'name of win'*) printf '%s\n' '1200x800 at=0,0 Score' ;;
  *'get name of menu bar item 2'*) printf '%s\n' Score ;;
  *) ;;
esac
EOF
cat > "${WORK}/bin/screencapture" << 'EOF'
#!/bin/sh
set -eu
for target do :; done
case "${target}" in
  */pre-zoom.png) printf '%s\n' unzoomed > "${target}" ;;
  */after.png) printf '%s\n' moved > "${target}" ;;
  *) printf '%s\n' control > "${target}" ;;
esac
EOF
cat > "${WORK}/bin/noop" << 'EOF'
#!/bin/sh
exit 0
EOF
cp "${WORK}/bin/noop" "${WORK}/bin/sleep"
cp "${WORK}/bin/noop" "${WORK}/bin/sips"
cp "${WORK}/bin/noop" "${WORK}/tools/test-app.sh"
cp "${WORK}/bin/noop" "${WORK}/.venv/bin/python"
chmod +x "${WORK}/bin/"* "${WORK}/.venv/bin/python" "${WORK}/App.app/Contents/MacOS/mscore"
export PATH="${WORK}/bin:${HOME}/.bun/bin:${PATH}"
touch "${WORK}/Score.mscz"
status=0
for script in drive-play navigator-click menu-title close-reopen; do
  code=0
  case "${script}" in
    menu-title)
      sh "${WORK}/tools/${script}.sh" "${WORK}/App.app/Contents/MacOS/mscore" 1 "${WORK}/Score.mscz" > "${WORK}/${script}.log" 2>&1 || code=$?
      ;;
    close-reopen)
      sh "${WORK}/tools/${script}.sh" "${WORK}/App.app" "${WORK}/Score.mscz" > "${WORK}/${script}.log" 2>&1 || code=$?
      ;;
    *)
      sh "${WORK}/tools/${script}.sh" "${WORK}/App.app/Contents/MacOS/mscore" "${WORK}/Score.mscz" "${WORK}/${script}" > "${WORK}/${script}.log" 2>&1 || code=$?
      ;;
  esac
  if [ "${code}" -eq 3 ]; then
    printf '%s: ok (quit refusal propagated)\n' "${script}"
  else
    printf '%s: FAIL (quit refusal returned %s, expected 3)\n' "${script}" "${code}" >&2
    cat "${WORK}/${script}.log" >&2
    status=1
  fi
done
cleanup "${status}"
