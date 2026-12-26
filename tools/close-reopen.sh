#!/bin/sh
# Close the app's window with its red close button, then reopen the app the way a Dock click or Launchpad does, and
# report whether the process stayed and whether a window came back.
# usage: close-reopen.sh <app bundle> <score>
# Runs on an empty data folder so the owner's session is untouched; needs no other copy of the app running.
set -eu
[ "$#" -eq 2 ] || {
  echo "usage: close-reopen.sh <app bundle> <score>" >&2
  exit 2
}
APP=${1:?usage: close-reopen.sh <app bundle> <score>}
SCORE=${2:?usage: close-reopen.sh <app bundle> <score>}
script_dir=$(dirname -- "$0")
HERE=$(CDPATH='' cd -- "${script_dir}/.." && pwd)
sh "${HERE}/tools/test-app.sh" "${APP}/Contents/MacOS/mscore" "${SCORE}"
FRESH=$(mktemp -d)
windows() {
  rows=$(sh "${HERE}/tools/bounded-ui.sh" windows "${HERE}/.build/ui-tools/windows" "${1:?usage: windows <pid>}")
  printf '%s\n' "${rows}" | awk '$1 == "layer" && $2 == 0 && $4 == "onscreen=true" {count++} END {print count+0}'
}
HOME="${FRESH}" TMPDIR="${FRESH}" "${APP}/Contents/MacOS/mscore" "${SCORE}" < /dev/null > /dev/null 2>&1 &
PID=$!
now=$(date +%s)
deadline=$((now + 60))
while :; do
  window_count=$(windows "${PID}")
  if [ "${window_count}" -ge 1 ]; then
    break
  fi
  now=$(date +%s)
  [ "${now}" -le "${deadline}" ] || {
    echo "no window within 60 s" >&2
    if kill -0 "${PID}" 2> /dev/null; then kill "${PID}"; fi
    exit 1
  }
  sleep 1
done
sleep 5
window_count=$(windows "${PID}")
echo "before close: ${window_count} window"
sh "${HERE}/tools/bounded-ui.sh" close-reopen --frontmost "${PID}" -e "tell application \"System Events\" to tell (first process whose unix id is ${PID}) to click (first button of window 1 whose subrole is \"AXCloseButton\")" > /dev/null
sleep 5
if kill -0 "${PID}" 2> /dev/null; then
  window_count=$(windows "${PID}")
  echo "after close: process alive, ${window_count} window"
else
  echo "after close: process exited"
fi
if [ -s "${FRESH}/mslite/session" ]; then
  session=$(head -c 300 "${FRESH}/mslite/session"/* 2> /dev/null)
  session=$(printf '%s\n' "${session}" | tr '\n' ' ')
  echo "session file left: ${session}"
fi
entries=$(find "${FRESH}/mslite" -mindepth 1 -maxdepth 1 -exec basename {} \;)
printf '%s\n' "${entries}" | tr '\n' ' '
echo
HOME="${FRESH}" TMPDIR="${FRESH}" "${APP}/Contents/MacOS/mscore" < /dev/null > /dev/null 2>&1 &
AGAIN=$!
sleep 15
quit=0
if kill -0 "${AGAIN}" 2> /dev/null; then
  window_count=$(windows "${AGAIN}")
  echo "reopen: process alive, ${window_count} window"
  rows=$(sh "${HERE}/tools/bounded-ui.sh" windows "${HERE}/.build/ui-tools/windows" "${AGAIN}")
  printf '%s\n' "${rows}" | grep "onscreen=true"
  if sh "${HERE}/quit-app.sh" "${AGAIN}"; then
    echo "reopen: quit cleanly"
  else
    quit=$?
    echo "reopen: ignored its quit, a dialog was holding it"
  fi
else
  echo "reopen: process exited by itself"
fi
rm -rf "${FRESH}"
[ "${quit}" -eq 0 ] || exit "${quit}"
