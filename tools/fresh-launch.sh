#!/bin/sh
# Launch the app on 1 score with an empty data folder, as on a first launch, and refuse when its main window fails to
# load, shows any window beside the score, or ignores its quit, which a modal dialog causes: the first launch opens
# straight onto the score.
# usage: fresh-launch.sh <mscore binary> <score>
# Runs the app with HOME pointed at a new empty folder, so its data folder (~/mslite) starts empty and the owner's stays
# untouched; give it a binary whose bundle identifier no running app shares, or macOS hands the score to that app.
set -eu
[ "$#" -eq 2 ] || {
  echo "usage: fresh-launch.sh <mscore binary> <score>" >&2
  exit 2
}
BINARY=${1:?usage: fresh-launch.sh <mscore binary> <score>}
SCORE=${2:?usage: fresh-launch.sh <mscore binary> <score>}
HERE=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
sh "${HERE}/tools/test-app.sh" "${BINARY}" "${SCORE}"
FRESH=$(mktemp -d)
HOME="${FRESH}" TMPDIR="${FRESH}" "${BINARY}" "${SCORE}" < /dev/null > /dev/null 2>&1 &
PID=$!
deadline=$(($(date +%s) + 60))
log=""
while [ -z "${log}" ]; do
  now=$(date +%s)
  [ "${now}" -le "${deadline}" ] || break
  if [ -d "${FRESH}/mslite/logs" ]; then
    logs=$(find "${FRESH}/mslite/logs" -name '*.log')
    log=$(printf '%s\n' "${logs}" | head -1)
  fi
  kill -0 "${PID}" 2> /dev/null || break
  sleep 1
done
if [ -z "${log}" ]; then
  if kill -0 "${PID}" 2> /dev/null; then kill "${PID}"; fi
  rm -rf "${FRESH}"
  echo "the app wrote no log within 60 s" >&2
  exit 1
fi
sleep 20
failed=$(awk '/Failed to load main qml/ {count++} END {print count+0}' "${log}")
rows=$(sh "${HERE}/tools/bounded-ui.sh" windows swift "${HERE}/tools/windows.swift" "${PID}")
windows=$(printf '%s\n' "${rows}" | awk '$1 == "layer" && $2 == 0 && $4 == "onscreen=true"')
count=$(printf '%s\n' "${windows}" | awk 'NF {count++} END {print count+0}')
quit=0
sh "${HERE}/quit-app.sh" "${PID}" || quit=$?
rm -rf "${FRESH}"
if [ "${quit}" -ne 0 ]; then
  echo "the app ignored its quit: a dialog was open" >&2
  exit 1
fi
if [ "${failed}" -gt 0 ]; then
  echo "the main window failed to load" >&2
  exit 1
fi
if [ "${count}" -ne 1 ]; then
  echo "the first launch shows ${count} windows, not the score alone:" >&2
  printf '%s\n' "${windows}" >&2
  exit 1
fi
echo "ok (1 window: ${windows})"
