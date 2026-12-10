#!/bin/sh
# Install the MuseScoreLite release check as a LaunchAgent, idempotently: at login and every 15 minutes;
# the check is 2 network reads, and launchd never starts a run while the previous one still runs.
# usage: schedule.sh <secrets folder> <score the checks open>
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SECRETS=${1:?usage: schedule.sh <secrets folder> <score>}
SCORE=${2:?usage: schedule.sh <secrets folder> <score>}
LABEL=org.mslite.auto-release
PLIST="${HOME}/Library/LaunchAgents/${LABEL}.plist"
mkdir -p "${HOME}/Library/LaunchAgents" "${HOME}/Library/Logs/mslite-release"
cat > "${PLIST}.new" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>${LABEL}</string>
  <key>ProgramArguments</key><array><string>/bin/sh</string><string>${HERE}/auto-release.sh</string></array>
  <key>EnvironmentVariables</key><dict>
    <key>MSCORE_SECRETS</key><string>${SECRETS}</string>
    <key>MSCORE_CHECK_SCORE</key><string>${SCORE}</string>
  </dict>
  <key>StartInterval</key><integer>900</integer>
  <key>RunAtLoad</key><true/>
  <key>StandardOutPath</key><string>${HOME}/Library/Logs/mslite-release/auto-release.out</string>
  <key>StandardErrorPath</key><string>${HOME}/Library/Logs/mslite-release/auto-release.out</string>
</dict>
</plist>
EOF
USER_ID=$(id -u)
plutil -lint "${PLIST}.new" > /dev/null
mv "${PLIST}.new" "${PLIST}"
if launchctl print "gui/${USER_ID}/${LABEL}" > /dev/null 2>&1; then
  launchctl bootout "gui/${USER_ID}/${LABEL}"
fi
launchctl bootstrap "gui/${USER_ID}" "${PLIST}"
echo ok
