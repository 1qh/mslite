#!/bin/sh
# Run the release's app checks on a copy of a built app, on whichever Mac this runs: the 4 gates, or every feature the
# owner uses. Each check launches a test copy under its own bundle identifier, never the owner's app or settings.
# usage: app-checks.sh <app> <score of 2 pages or more> gates|features
set -eu
[ "$#" -eq 3 ] || {
  echo "usage: app-checks.sh <app> <score> gates|features" >&2
  exit 2
}
APP=${1:?usage: app-checks.sh <app> <score> gates|features}
SCORE=${2:?usage: app-checks.sh <app> <score> gates|features}
KIND=${3:?usage: app-checks.sh <app> <score> gates|features}
script_dir=$(dirname -- "$0")
HERE=$(CDPATH='' cd -- "${script_dir}/.." && pwd)
[ "${MSLITE_UI_PREFLIGHT_DONE:-}" = 1 ] || sh "${HERE}/tools/menu-title.sh" --preflight > /dev/null
if [ ! -x "${HERE}/.venv/bin/python" ]; then
  sh "${HERE}/setup.sh"
fi
if [ "${KIND}" = features ]; then
  ARTIFACTS=${MSCORE_CHECK_ARTIFACTS:-${HERE}/.build/checks}
  mkdir -p "${ARTIFACTS}"
  CAPTURES=$(mktemp -d "${ARTIFACTS}/${KIND}.XXXXXX")
  printf 'check captures: %s\n' "${CAPTURES}"
fi
WORK=$(mktemp -d)
cleanup() {
  result=$?
  trap - EXIT
  if [ -d "${WORK}/test/mscore.app" ]; then
    if /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "${WORK}/test/mscore.app"; then
      :
    else
      cleanup_result=$?
      [ "${result}" -ne 0 ] || result=${cleanup_result}
    fi
  fi
  if rm -rf "${WORK}"; then
    :
  else
    cleanup_result=$?
    [ "${result}" -ne 0 ] || result=${cleanup_result}
  fi
  exit "${result}"
}
trap cleanup EXIT
sh "${HERE}/pipeline-copy.sh" "${APP}" "${WORK}/test/mscore.app" org.musescore.MuseScoreLite.test > /dev/null
TEST_BINARY="${WORK}/test/mscore.app/Contents/MacOS/mscore"
case "${KIND}" in
  gates)
    sh "${HERE}/window-check.sh" "${TEST_BINARY}" "${SCORE}"
    sh "${HERE}/net-check.sh" "${TEST_BINARY}" "${SCORE}"
    sh "${HERE}/export-check.sh" "${TEST_BINARY}" "${SCORE}"
    sh "${HERE}/tools/fresh-launch.sh" "${TEST_BINARY}" "${SCORE}"
    ;;
  features)
    DRIVE_PANELS="Palettes,Layout,Properties,Selection filter,History,Navigator,Timeline,Mixer,Percussion" \
      sh "${HERE}/tools/drive-play.sh" "${TEST_BINARY}" "${SCORE}" "${CAPTURES}/panels" 2
    sh "${HERE}/tools/navigator-click.sh" "${TEST_BINARY}" "${SCORE}" "${CAPTURES}/click"
    sh "${HERE}/tools/menu-title.sh" "${TEST_BINARY}" 3 "${SCORE}"
    (cd "${HERE}" && .venv/bin/python -m tools.remember_probe "${TEST_BINARY}" "${SCORE}" && .venv/bin/python -m tools.metronome_pick "${TEST_BINARY}" "${SCORE}")
    sh "${HERE}/tools/isolation-check.sh" "${TEST_BINARY}" "${SCORE}"
    sh "${HERE}/tools/keyboard-check.sh" "${TEST_BINARY}" "${SCORE}" "${CAPTURES}/keys"
    sh "${HERE}/tools/practice-check.sh" "${TEST_BINARY}" "${SCORE}" "${CAPTURES}/practice"
    ;;
  *)
    echo "unknown check kind ${KIND}: gates or features" >&2
    exit 2
    ;;
esac
