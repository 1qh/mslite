#!/bin/sh
# Copy an installed MuseScoreLite into a separate app under its own bundle identifier, for running as a server.
# macOS sends a file opened from Finder, Launchpad or `open` to any running app with the same bundle identifier,
# so servers run from the installed app take the owner's file and show no window; this copy never shares that id.
# usage: pipeline-copy.sh <installed .app> <destination .app> [bundle identifier] [sound picks JSON]
set -e
[ "$#" -le 4 ] || {
  echo 'pipeline-copy.sh takes at most 4 arguments' >&2; exit 2
}
FROM=${1:?usage: pipeline-copy.sh <installed .app> <destination .app>}
TO=${2:?usage: pipeline-copy.sh <installed .app> <destination .app>}
ID=${3-org.musescore.MuseScoreLite.pipeline}
[ -n "${ID}" ] || {
  echo 'bundle identifier must not be empty' >&2; exit 2
}
PICKS=playback.mixer.rememberedTrackInputs
if [ "$#" -ge 4 ]; then
  [ -f "$4" ] || {
    echo "sound picks file missing: $4" >&2; exit 1
  }
  python3 -m json.tool "$4" > /dev/null
  VALUE=$(cat "$4")
else
  SOURCE_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${FROM}/Contents/Info.plist")
  VALUE=$(defaults read "${SOURCE_ID}" "${PICKS}" 2> /dev/null) || {
    echo "${SOURCE_ID} holds no ${PICKS}: supply sound picks JSON or pick track sounds in the installed app" >&2
    exit 1
  }
fi
rm -rf "${TO}.new"
ditto "${FROM}" "${TO}.new"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier ${ID}" "${TO}.new/Contents/Info.plist"
# the copy is a local derivative signed ad hoc, so a quarantine it inherits would make Gatekeeper refuse to open it
xattr -dr com.apple.quarantine "${TO}.new"
codesign --force --deep --sign - "${TO}.new" 2> /dev/null
GOT=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${TO}.new/Contents/Info.plist")
[ "${GOT}" = "${ID}" ] || {
  echo "the copy does not carry ${ID}" >&2
  exit 1
}
# the copy reads its own preferences under its own identifier, so it starts with none of the owner's sound picks and
# every practice video it exports is silent while exiting 0: write the chosen picks into the copy's domain
defaults write "${ID}" "${PICKS}" -string "${VALUE}"
COPIED=$(defaults read "${ID}" "${PICKS}")
[ "${COPIED}" = "${VALUE}" ] || {
  echo "${ID} did not take ${PICKS}" >&2
  exit 1
}
if [ -d "${TO}" ]; then
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "${TO}"
fi
rm -rf "${TO}"
mv "${TO}.new" "${TO}"
echo ok
