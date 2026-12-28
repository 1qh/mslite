#!/bin/sh
# Open a score in a test copy of the app on an empty data folder, press Space to play, and save screenshots of every
# on-screen window the app shows: the score window first, then each floating panel.
# usage: drive-play.sh <test copy's mscore binary> <score> <screenshot folder> [seconds of playback before the shot]
# DRIVE_PANELS names View menu items to open first, comma separated, such as Mixer,Properties.
set -eu
[ "$#" -ge 3 ] || {
  echo "usage: drive-play.sh <test copy's mscore binary> <score> <screenshot folder> [seconds]" >&2
  exit 2
}
BINARY=${1:?missing binary}
SCORE=${2:?missing score}
SHOTS=${3:?missing shots}
PLAY_SECONDS=${4:-6}
HERE=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
driver="${HERE}/tools/bounded-ui.sh"
sh "${HERE}/tools/test-app.sh" "${BINARY}" "${SCORE}"
# the app alone gets its own temp folder, where MuseScore keeps the socket its instances find each other by, so it
# can never reach a copy of the app the owner has open, and an empty home, so its data folder starts empty; the
# osascript calls keep the shell's own, or System Events loses the process's menu bar
FRESH=$(mktemp -d)
mkdir -p "${SHOTS}"
. "${HERE}/tools/quit-on-exit.sh"
HOME="${FRESH}" TMPDIR="${FRESH}" "${BINARY}" "${SCORE}" < /dev/null > "${SHOTS}/app.log" 2>&1 &
PID=$!
# the score window sits at layer 0 and floating panels at layer 3
onscreen() {
  rows=$(sh "${HERE}/tools/bounded-ui.sh" windows "${HERE}/.build/ui-tools/windows" "${PID}")
  printf '%s\n' "${rows}" | awk '$(1) == "layer" && ($(2) == 0 || $(2) == 3) && $(4) == "onscreen=true"'
}
now=$(date +%s)
deadline=$((now + 60))
while :; do
  shown=$(onscreen)
  [ -z "${shown}" ] || break
  now=$(date +%s)
  [ "${now}" -le "${deadline}" ] || {
    echo "no window within 60 s" >&2

    exit 1
  }
  sleep 1
done
sleep 5
# the menu bar exists only for the frontmost app, so bring it forward before any menu click
sh "${driver}" drive-play --frontmost "${PID}" \
  -e 'delay 2' > /dev/null
# open each View menu item DRIVE_PANELS names (comma separated), so floating panels show as windows of their own
panels=$(printf '%s\n' "${DRIVE_PANELS:-}" | tr ',' '\n')
panel_ids() {
  printf '%s\n' "${1?missing window listing}" | awk '$2 == 3 && $6 ~ /^id=[1-9][0-9]*$/ {print substr($6,4)}'
}
expected=0
requested=''
shown=$(onscreen)
main_id=$(printf '%s\n' "${shown}" | awk '$2 == 0 && $6 ~ /^id=[1-9][0-9]*$/ {print substr($6,4); exit}')
[ -n "${main_id}" ] || {
  echo 'no score window before opening panels' >&2
  exit 1
}
previous=$(panel_ids "${shown}")
while IFS= read -r panel; do
  [ -n "${panel}" ] || continue
  expected=$((expected + 1))
  sh "${driver}" drive-play --frontmost "${PID}" \
    -e 'delay 1' -e "tell application \"System Events\" to tell (first process whose unix id is ${PID}) to click menu item \"${panel}\" of menu 1 of menu bar item \"View\" of menu bar 1" < /dev/null > /dev/null
  sleep 2
  shown=$(onscreen)
  current=$(panel_ids "${shown}")
  opened=$(printf '%s\n' "${current}" | awk -v old="${previous}" 'BEGIN {split(old,a); for(i in a) seen[a[i]]=1} NF && !($1 in seen) {print}')
  case "${opened}" in
    '' | *[!0-9]*)
      echo "${panel}: expected one new floating window, found ids: ${opened:-none}" >&2
      exit 1
      ;;
    *) ;;
  esac
  requested="${requested} ${opened}"
  previous=${current}
done << EOF
${panels}
EOF
sh "${driver}" drive-play --frontmost "${PID}" \
  -e 'delay 1' -e 'tell application "System Events" to key code 49' > /dev/null
sleep "${PLAY_SECONDS}"
count=0
captured=0
score=0
shown=$(onscreen)
ids=$(printf '%s\n' "${shown}" | sed -n 's/.* id=\([0-9]*\).*/\1/p')
for id in ${ids}; do
  count=$((count + 1))
  sh "${driver}" drive-play screencapture -x -o -l "${id}" "${SHOTS}/window-${count}.png"
  sips -Z 1600 "${SHOTS}/window-${count}.png" --out "${SHOTS}/window-${count}.png" > /dev/null
  [ -s "${SHOTS}/window-${count}.png" ] || exit 1
  case "${requested} " in
    *" ${id} "*) captured=$((captured + 1)) ;;
    *) ;;
  esac
  if [ "${id}" = "${main_id}" ]; then score=1; fi
done
if [ "${captured}" -ne "${expected}" ] || [ "${score}" -ne 1 ]; then
  echo "captured ${captured} of ${expected} requested panels and ${count} windows total: ${DRIVE_PANELS:-}" >&2
  exit 1
fi
# every window, floating panels above all, must lie inside the screen's visible area, where a capture of the window
# alone cannot tell
placed=0
sh "${driver}" onscreen "${HERE}/.build/ui-tools/onscreen" "${PID}" > "${SHOTS}/onscreen.txt" 2>&1 || placed=1
quit=0
sh "${HERE}/quit-app.sh" "${PID}" || quit=$?
PID=''
rm -rf "${FRESH}"
[ "${quit}" -eq 0 ] || exit "${quit}"
[ "${placed}" -eq 0 ] || {
  cat "${SHOTS}/onscreen.txt" >&2
  exit 1
}
[ "${count}" -gt 0 ] || {
  echo "no on-screen window to capture" >&2
  exit 1
}
# a floating window that grew to its content and never shrank shows an empty band beside it
"${HERE}/.venv/bin/python" "${HERE}/tools/panel_band.py" "${SHOTS}"/window-*.png < /dev/null > /dev/null || exit 1
# a QML binding that names something absent logs a TypeError or ReferenceError and leaves its control dead
if grep -E 'qrc:[^ ]+\.qml:[0-9]+.*(TypeError|ReferenceError|Unable to assign)' "${SHOTS}/app.log" > "${SHOTS}/qml-errors.txt"; then
  echo "QML errors in the app's log:" >&2
  errors=$(sed 's/.*| //' "${SHOTS}/qml-errors.txt")
  errors=$(printf '%s\n' "${errors}" | sort)
  printf '%s\n' "${errors}" | uniq -c >&2
  exit 1
fi
echo "ok (${count} windows captured in ${SHOTS}; quit status ${quit})"
