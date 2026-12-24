#!/bin/sh
# Prove the bold application menu shows the open score's name: launch a test copy on each score given, several times,
# read the menu bar's 2nd item every 2 s for 8 s after the window appears, and refuse any reading that is not the
# score's file name without its extension.
# usage: menu-title.sh <test copy's mscore binary> <launches per score> <score>...
# MENU_TITLE_LOGS, when set, names a folder that keeps each launch's own output.
set -eu
script_dir=$(dirname -- "$0")
HERE=$(CDPATH='' cd -- "${script_dir}/.." && pwd)
driver="${HERE}/tools/bounded-ui.sh"
if [ "$#" -eq 1 ] && [ "$1" = --preflight ]; then
  sh "${HERE}/tools/build-ui.sh"
  sh "${driver}" accessibility -e 'tell application "System Events" to count UI elements of process "Dock"'
  capture_dir=$(mktemp -d)
  trap 'rm -f "${capture_dir}/screen.png"; rmdir "${capture_dir}"' EXIT
  status=0
  sh "${driver}" screen-recording screencapture -x -m "${capture_dir}/screen.png" || status=$?
  if [ "${status}" -ne 0 ] || [ ! -s "${capture_dir}/screen.png" ]; then
    echo 'screen-recording: Allow /usr/sbin/screencapture and /bin/sh in System Settings > Privacy & Security > Screen & System Audio Recording' >&2
    exit 1
  fi
  exit 0
fi
menu_ui() {
  sh "${driver}" menu-title "$@"
}
[ "$#" -ge 3 ] || {
  echo "usage: menu-title.sh <test copy's mscore binary> <launches per score> <score>..." >&2
  exit 2
}
BINARY=${1:?missing binary}
LAUNCHES=${2:?missing launches}
shift 2
sh "${HERE}/tools/test-app.sh" "${BINARY}" "$@"
wrong=0
readings=0
for score in "$@"; do
  want=$(basename "${score}" .mscz)
  launch=0
  while [ "${launch}" -lt "${LAUNCHES}" ]; do
    launch=$((launch + 1))
    sh "${HERE}/tools/test-app.sh" "${BINARY}"
    fresh=$(mktemp -d)
    log=/dev/null
    [ -z "${MENU_TITLE_LOGS:-}" ] || log="${MENU_TITLE_LOGS}/${want}-${launch}.log"
    HOME="${fresh}" TMPDIR="${fresh}" "${BINARY}" "${score}" < /dev/null > "${log}" 2>&1 &
    pid=$!
    now=$(date +%s)
    deadline=$((now + 60))
    # the window appears before the score has loaded, and until it has the title is rightly the app's own name, so the
    # readings start once the score window carries the score's name
    while :; do
      rows=$(sh "${HERE}/tools/bounded-ui.sh" windows "${HERE}/.build/ui-tools/windows" "${pid}")
      if printf '%s\n' "${rows}" | awk -v want=" ${want}" '/onscreen=true/ && index($0, want) {found=1} END {exit !found}'; then
        break
      fi
      now=$(date +%s)
      [ "${now}" -le "${deadline}" ] || {
        echo "${want} launch ${launch}: no window showing the score within 60 s"
        sh "${HERE}/quit-app.sh" "${pid}"
        rm -rf "${fresh}"
        exit 1
      }
      sleep 1
    done
    menu_ui -e "tell application \"System Events\" to set frontmost of (first process whose unix id is ${pid}) to true" \
      -e 'delay 1' > /dev/null
    seen=""
    for _ in 1 2 3 4; do
      sleep 2
      title=$(menu_ui -e "tell application \"System Events\" to tell (first process whose unix id is ${pid}) to get name of menu bar item 2 of menu bar 1")
      readings=$((readings + 1))
      seen="${seen} ${title}"
      [ "${title}" = "${want}" ] || wrong=$((wrong + 1))
    done
    echo "${want} launch ${launch}:${seen}"
    quit=0
    sh "${HERE}/quit-app.sh" "${pid}" || quit=$?
    rm -rf "${fresh}"
    [ "${quit}" -eq 0 ] || exit "${quit}"
  done
done
[ "${wrong}" -eq 0 ] || {
  echo "${wrong} of ${readings} readings were not the score's name" >&2
  exit 1
}
echo "ok (${readings} readings, every one the open score's name)"
