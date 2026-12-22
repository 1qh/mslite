#!/bin/sh
# Release MuseScoreLite when the head of upstream's current release branch moves, run at login and every 15 minutes by schedule.sh.
# Publishes nothing on any failure, and raises a macOS notification naming the log instead.
# Needs MSCORE_SECRETS and MSCORE_CHECK_SCORE, as release.sh does.
# a shell reads its script as it runs, so a pull or an edit mid-run would splice the run: run from a private copy
if [ -z "${MSLITE_SCRIPT_HOME:-}" ]; then
  MSLITE_SCRIPT_HOME=$(cd "$(dirname "$0")" && pwd)
  export MSLITE_SCRIPT_HOME
  copy=$(mktemp)
  cp "$0" "${copy}"
  exec sh "${copy}" "$@"
fi
trap 'rm -f "$0"' EXIT
HERE=${MSLITE_SCRIPT_HOME}
unset MSLITE_SCRIPT_HOME
export PATH="${HOME}/.local/bin:${HOME}/.bun/bin:/opt/homebrew/bin:/usr/local/bin:${PATH}"
if [ "${MSLITE_RELEASE_LOG_DIR+x}" = x ]; then
  [ -n "${MSLITE_RELEASE_LOG_DIR}" ] || {
    echo 'release log folder must not be empty' >&2; exit 2
  }
else
  MSLITE_RELEASE_LOG_DIR="${HOME}/Library/Logs/mslite-release"
fi
export MSLITE_RELEASE_LOG_DIR
# 1 log per run, never overwritten, and a FAILED marker that stays until a release succeeds: a notification alone is missed
mkdir -p "${MSLITE_RELEASE_LOG_DIR}"
timestamp=$(date +%Y%m%d-%H%M%S) || exit 1
LOG=$(mktemp "${MSLITE_RELEASE_LOG_DIR}/release-${timestamp}.XXXXXX") || exit 1
FAILED="${MSLITE_RELEASE_LOG_DIR}/FAILED"
mkdir -p "$(dirname "${LOG}")"
LATEST=$(gh api repos/musescore/MuseScore/releases/latest --jq .tag_name) || exit 1
BRANCH=${MSCORE_BRANCH:-$(echo "${LATEST#v}" | cut -d. -f1-2)}
REMOTE=$(git ls-remote https://github.com/musescore/MuseScore.git "refs/heads/${BRANCH}") || exit 1
HEAD_SHA=${REMOTE%%	*}
if [ -z "${HEAD_SHA}" ]; then
  echo "upstream has no branch ${BRANCH}" >&2
  exit 1
fi
SHORT=$(echo "${HEAD_SHA}" | cut -c1-8)
if gh release view "${SHORT}" --repo "${MSCORE_FORK:-1qh/MuseScore}" > /dev/null 2>&1; then
  echo ok
  exit 0
fi
# a head that already failed waits for a fix (the marker names its log) rather than rebuilding every 15 minutes
if [ -f "${FAILED}" ] && grep -q " at ${SHORT}: " "${FAILED}"; then
  echo "skipped: ${BRANCH} at ${SHORT} failed before, see ${FAILED}" >&2
  exit 1
fi
if sh "${HERE}/release.sh" > "${LOG}" 2>&1 < /dev/null; then
  if [ "${MSCORE_SKIP_PUBLISH:-}" = 1 ]; then
    echo "checked ${BRANCH} at ${HEAD_SHA}; publication skipped"
  else
    sh "${HERE}/tools/bounded-ui.sh" auto-release -e "display notification \"Released ${BRANCH} at ${HEAD_SHA}\" with title \"MuseScoreLite\"" > /dev/null
  fi
  echo ok
  exit 0
fi
NOW=$(date +%Y-%m-%dT%H:%M)
printf '%s %s at %s: %s\n' "${NOW}" "${BRANCH}" "${SHORT}" "${LOG}" >> "${FAILED}"
sh "${HERE}/tools/bounded-ui.sh" auto-release -e "display notification \"Release failed, see ${LOG}\" with title \"MuseScoreLite\"" > /dev/null
tail -20 "${LOG}" >&2
exit 1
