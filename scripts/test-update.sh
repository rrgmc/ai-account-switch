#!/usr/bin/env bash
# Tests an update from an older build to a newer one, in demo mode, with a throwaway key and a feed
# on this Mac.
#
#   bash scripts/test-update.sh          installs the update without a click, and checks that the new version starts
#                                        First it checks that the menu bar shows the update.
#   bash scripts/test-update.sh --show   shows the General page, to click through the update
#
# Both are Debug builds, so the updated app also starts as a demo, and they declare the test scheme.
# Their own bundle ID keeps Sparkle's settings and installer away from an installed copy.
set -euo pipefail

fail() {
  echo "test-update.sh: $1" >&2
  exit 1
}

show=false
if [ $# -gt 0 ]; then
  [ $# -eq 1 ] && [ "$1" = --show ] || fail "usage: bash scripts/test-update.sh [--show]"
  show=true
fi

cd "$(dirname "$0")/.."
out="$PWD/build/update-test"
bundle_id=com.rrgmc.ai-account-switch.update-test
built="$out/derived/Build/Products/Debug/AI Account Switch.app"
app="$out/installed/AI Account Switch.app"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
server=

plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$2/Contents/Info.plist"; }
app_pid() { pgrep -f "^$app/Contents/MacOS/" || true; }
app_is_running() { [ -n "$(app_pid)" ]; }
installer_pid() { pgrep -f "Autoupdate $bundle_id" || true; }

clean_up() {
  local pid
  for pid in $(app_pid) $(installer_pid) $server; do kill "$pid" 2> /dev/null || true; done
  for copy in "$built" "$app"; do "$lsregister" -u "$copy" > /dev/null 2>&1 || true; done
  defaults delete "$bundle_id" > /dev/null 2>&1 || true
  rm -rf "$HOME/Library/Caches/$bundle_id"
}
trap clean_up EXIT

# wait_for <seconds> <what> <command...>
wait_for() {
  local seconds=$1 what=$2
  shift 2
  for ((i = 0; i < seconds * 2; i++)); do
    if "$@"; then return; fi
    sleep 0.5
  done
  fail "$what didn't happen in $seconds seconds"
}

clean_up
rm -rf "$out/installed" "$out/feed"
mkdir -p "$out/installed" "$out/feed"
key=$(openssl rand -base64 32)
public_key=$(swift scripts/sparkle-public-key.swift <<< "$key")
port=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')

xcodegen --quiet --spec App/project.yml
build() {
  xcodebuild -project App/AIAccountSwitch.xcodeproj -scheme AIAccountSwitch -configuration Debug \
    -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$out/derived" -quiet \
    MARKETING_VERSION="0.0.$1" CURRENT_PROJECT_VERSION="$1" PRODUCT_BUNDLE_IDENTIFIER="$bundle_id" \
    SPARKLE_FEED_URL="http://localhost:$port/appcast.xml" SPARKLE_PUBLIC_KEY="$public_key" build
  [ "$(plist CFBundleURLTypes:1:CFBundleURLSchemes:0 "$built")" = ai-account-switch-test ] \
    || fail "the app has the wrong link scheme"
}
build 1
ditto "$built" "$app"
build 2
hdiutil create -quiet -volname "Update test" -srcfolder "$built" -format UDZO "$out/feed/update.dmg"
echo "- A line of the release notes." > "$out/feed/update.md"
SPARKLE_PRIVATE_KEY=$key bash scripts/make-appcast.sh "$out/feed" "http://localhost:$port" \
  "$out/derived/SourcePackages/artifacts/sparkle/Sparkle/bin"
python3 -u -m http.server "$port" --bind 127.0.0.1 --directory "$out/feed" > "$out/server.log" 2>&1 &
server=$!
wait_for 10 "the start of the web server" curl -fs -o /dev/null "http://localhost:$port/appcast.xml"

if $show; then
  open -n -a "$app" --args --demo-updates --demo-settings general
  echo "Click the menu bar icon and Show update, or Check now. Press Return here to end the test."
  read -r
  echo "The installed version is $(plist CFBundleShortVersionString "$app")."
  exit 0
fi

# A scheduled check shows its result only in the menu bar, and installs nothing.
start=$(date '+%Y-%m-%d %H:%M:%S')
open -n -a "$app" --args --demo-updates
shows_notice() {
  /usr/bin/log show --start "$start" --predicate \
    "processImagePath BEGINSWITH '$app' AND subsystem == 'com.rrgmc.ai-account-switch'" \
    | grep -q "Showing the update notice"
}
wait_for 15 "the update notice" shows_notice
[ "$(plist CFBundleVersion "$app")" = 1 ] || fail "the update was installed without a question"
kill "$(app_pid)"
app_has_ended() { [ -z "$(app_pid)" ]; }
wait_for 10 "the end of the old version" app_has_ended
# Forget the check, so that the next start checks again.
defaults delete "$bundle_id"

# Sparkle then downloads the update at the start. The app installs it at once and starts again.
defaults write "$bundle_id" SUAutomaticallyUpdate -bool YES
open -n -a "$app" --args --demo-updates
wait_for 10 "the start of the old version" app_is_running
old_pid=$(app_pid)
is_updated() { [ "$(plist CFBundleVersion "$app" 2> /dev/null)" = 2 ]; }
is_restarted() { app_is_running && [ "$(app_pid)" != "$old_pid" ]; }
wait_for 30 "the update" is_updated
wait_for 20 "the start of the new version" is_restarted
codesign --verify --deep --strict "$app"
echo "Updated from 0.0.1 to $(plist CFBundleShortVersionString "$app")"
