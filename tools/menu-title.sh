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
  processes=$(ps -axo pid=,comm=)
  stale=$(printf '%s\n' "${processes}" | awk '/\/test\/mscore\.app\/Contents\/MacOS\/mscore$/ {print $1}')
  if [ -n "${stale}" ]; then
    echo "test copy still running, pid ${stale}" >&2
    exit 1
  fi
  running=$(sh "${driver}" test-copies -l JavaScript -e '
    ObjC.import("AppKit")
    const copies = $.NSRunningApplication.runningApplicationsWithBundleIdentifier("org.musescore.MuseScoreLite.test")
    ObjC.unwrap(copies).map(app => String(app.processIdentifier)).join(" ")')
  if [ -n "${running}" ]; then
    echo "test copy still running, pid ${running}" >&2
    exit 1
  fi
  sh "${HERE}/tools/build-ui.sh"
  sh "${driver}" accessibility -e 'tell application "System Events" to count UI elements of process "Dock"'
  alerts=$(sh "${driver}" system-dialogs -l JavaScript -e '
    ObjC.import("CoreGraphics")
    const windows = ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(17, 0)))
    const visible = new Set(windows.filter(w => w.kCGWindowLayer >= 0).map(w => w.kCGWindowOwnerPID))
    const processes = Application("System Events").applicationProcesses
    const owners = new Set(["UserNotificationCenter", "universalAccessAuthWarn", "SecurityAgent",
      "CoreServicesUIAgent", "ReportCrash", "Problem Reporter", "CoreAuthUI", "SecurityAgentHelper",
      "System Events", "authorizationhost", "UserNotificationCenterAgent", "askpermissiond"])
    function textOf(element) {
      if (element.role() === "AXStaticText") return element.value() || element.name() || ""
      return element.uiElements().map(textOf).filter(Boolean).join(" ")
    }
    const notices = []
    for (const pid of visible) {
      for (const proc of processes.whose({unixId: pid})()) {
        const owner = proc.name()
        for (const win of proc.windows()) {
          const role = win.subrole()
          if (owners.has(owner) || role === "AXSystemDialog" || role === "AXAlert" ||
              (role === "AXDialog" && proc.backgroundOnly())) {
            notices.push(owner + ": " + (win.name() || "") + " " + textOf(win))
          }
        }
      }
    }
    notices.join("\n")')
  if [ -n "${alerts}" ]; then
    printf 'system dialog on screen: %s\n' "${alerts}" >&2
    exit 1
  fi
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
window_query() {
  query="tell application \"System Events\"
    set resultRows to \"\"
    if exists (first process whose unix id is ${1:?missing pid}) then
      repeat with win in windows of (first process whose unix id is ${1})
        set winTitle to name of win
        if winTitle is not missing value then
          set {x, y} to position of win
          set {w, h} to size of win
          set resultRows to resultRows & w & \"x\" & h & \" at=\" & x & \",\" & y & \" \" & winTitle & linefeed
        end if
      end repeat
    end if
    return resultRows
  end tell"
}
[ "$#" -ge 3 ] || {
  echo "usage: menu-title.sh <test copy's mscore binary> <launches per score> <score>..." >&2
  exit 2
}
BINARY=${1:?missing binary}
LAUNCHES=${2:?missing launches}
shift 2
sh "${HERE}/tools/test-app.sh" "${BINARY}" "$@"
. "${HERE}/tools/quit-on-exit.sh"
wrong=0
readings=0
for score in "$@"; do
  want=$(basename "${score}" .mscz)
  launch=0
  while [ "${launch}" -lt "${LAUNCHES}" ]; do
    launch=$((launch + 1))
    sh "${HERE}/tools/test-app.sh" "${BINARY}"
    fresh=$(mktemp -d)
    check_home=${fresh}
    log=/dev/null
    [ -z "${MENU_TITLE_LOGS:-}" ] || log="${MENU_TITLE_LOGS}/${want}-${launch}.log"
    HOME="${fresh}" TMPDIR="${fresh}" "${BINARY}" "${score}" < /dev/null > "${log}" 2>&1 &
    PID=$!
    window_query "${PID}"
    now=$(date +%s)
    deadline=$((now + 60))
    # the window appears before the score has loaded, and until it has the title is rightly the app's own name, so the
    # readings start once the score window carries the score's name
    while :; do
      rows=$(sh "${HERE}/tools/bounded-ui.sh" windows "${HERE}/.build/ui-tools/windows" "${PID}")
      titles=$(sh "${driver}" menu-title -e "${query}") || {
        exit 1
      }
      if printf '%s\n' "${rows}" "${titles}" | awk -v want="${want}" '
        $1 == "layer" && $4 == "onscreen=true" {shown[$3, $7]=1}
        ($1, $2) in shown && index($0, $1 " " $2 " " want) == 1 {found=1}
        END {exit !found}'; then
        break
      fi
      now=$(date +%s)
      [ "${now}" -le "${deadline}" ] || {
        echo "${want} launch ${launch}: no window showing the score within 60 s"
        exit 1
      }
      sleep 1
    done
    menu_ui --frontmost "${PID}" \
      -e 'delay 1' > /dev/null
    seen=""
    for _ in 1 2 3 4; do
      sleep 2
      title=$(menu_ui --frontmost "${PID}" -e "tell application \"System Events\" to tell (first process whose unix id is ${PID}) to get name of menu bar item 2 of menu bar 1")
      readings=$((readings + 1))
      seen="${seen} ${title}"
      [ "${title}" = "${want}" ] || wrong=$((wrong + 1))
    done
    echo "${want} launch ${launch}:${seen}"
    quit=0
    sh "${HERE}/quit-app.sh" "${PID}" || quit=$?
    PID=''
    rm -rf "${fresh}"
    check_home=''
    [ "${quit}" -eq 0 ] || exit "${quit}"
  done
done
[ "${wrong}" -eq 0 ] || {
  echo "${wrong} of ${readings} readings were not the score's name" >&2
  exit 1
}
echo "ok (${readings} readings, every one the open score's name)"
