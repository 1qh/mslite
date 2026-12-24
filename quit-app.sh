#!/bin/sh
# Quit an app process the way the user would, so it saves its session cleanly, and kill it only when it does not exit
# within 10 seconds, exiting 3 then: a killed MuseScore marks its session unclean and asks to restore it on the next launch,
# and an app that ignores its quit is holding a modal dialog.
# usage: quit-app.sh <pid>
PID=${1:?usage: quit-app.sh <pid>}
driver="$(dirname -- "$0")/tools/bounded-ui.sh"
request=0
sh "${driver}" quit-app -l JavaScript -e "ObjC.import('AppKit'); \$.NSRunningApplication.runningApplicationWithProcessIdentifier(${PID}).terminate" > /dev/null || request=$?
deadline=$(($(date +%s) + 10))
while kill -0 "${PID}" 2> /dev/null; do
  now=$(date +%s)
  if [ "${now}" -gt "${deadline}" ]; then
    # only the app's own windows, never the whole screen, which holds whatever else the owner has open
    shots=""
    here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd) || exit $?
    rows=$(sh "${here}/tools/bounded-ui.sh" windows "${here}/.build/ui-tools/windows" "${PID}" 2> /dev/null) || exit $?
    ids=$(printf '%s\n' "${rows}" | sed -n 's/.* id=\([0-9]*\).*/\1/p') || exit $?
    for id in ${ids}; do
      shot="${TMPDIR:-/tmp}/quit-app-${PID}-${id}.png"
      sh "${driver}" quit-app screencapture -x -o -l "${id}" "${shot}" 2> /dev/null && shots="${shots} ${shot}"
    done
    echo "quit-app: ${PID} ignored its quit for 10 s and was killed; a modal dialog was holding it; its windows:${shots:- none on screen}" >&2
    kill "${PID}" 2> /dev/null
    exit 3
  fi
  sleep 1
done
exit "${request}"
