#!/bin/sh
# Refuse a launch of any app but a test copy, and give the test copy empty settings: settings live under the bundle
# identifier, so only a copy under org.musescore.MuseScoreLite.test can be launched without touching the owner's.
# usage: test-app.sh <mscore binary> [score...]   every score named must exist, or the launch would measure nothing      make a test copy with: pipeline-copy.sh <app> <copy> org.musescore.MuseScoreLite.test
set -eu
TEST_ID=org.musescore.MuseScoreLite.test
BINARY=${1:?usage: test-app.sh <mscore binary> [score...]}
plist="$(dirname -- "${BINARY}")/../Info.plist"
id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${plist}") || {
  echo "refused: cannot read bundle identifier from ${plist}" >&2
  exit 1
}
[ "${id}" = "${TEST_ID}" ] || {
  echo "refused: ${BINARY} is ${id:-no app}, not a test copy under ${TEST_ID}; launching it would use that app's settings" >&2
  exit 1
}
shift
for score in "$@"; do
  [ -f "${score}" ] || {
    echo "refused: no score at ${score}; a launch on a missing file opens nothing and measures nothing" >&2
    exit 1
  }
done
domains=$(defaults domains)
domains=$(printf '%s\n' "${domains}" | tr ',' '\n')
if printf '%s\n' "${domains}" | awk -v id="${TEST_ID}" '{gsub(/^[[:space:]]+|[[:space:]]+$/, "")} $0 == id {found=1} END {exit !found}'; then
  settings=$(defaults read "${TEST_ID}")
  compact=$(printf '%s' "${settings}" | tr -d '[:space:]')
  if [ "${compact}" != '{}' ]; then
    defaults delete "${TEST_ID}"
  fi
fi
