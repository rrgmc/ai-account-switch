#!/usr/bin/env bash
# Tests and builds the app, signs it with a Developer ID, has Apple notarize the disk image, and
# staples the ticket to it. Then it writes the signed update feed, except for a prerelease. The
# release workflow runs this. It publishes nothing.
#
#   bash scripts/release-macos.sh <version>          the real release
#   bash scripts/release-macos.sh <version> --test   signed ad hoc, not notarized
#
# A test build declares the test scheme in place of `claude`, so macOS never sends it real links.
# It has no update feed.
#
# The disk image and appcast.xml go to build/release/. The real release needs both Sparkle keys:
#   SPARKLE_PRIVATE_KEY  signs the update and the feed, as `generate_keys -x` writes it
#   SPARKLE_PUBLIC_KEY   goes into the app, which accepts only updates signed with the private key
# These environment variables change the defaults:
#   SIGN_IDENTITY    the signing identity (default: the keychain's Developer ID Application)
#   NOTARY_KEY       the path of an App Store Connect API key's .p8 file, with NOTARY_KEY_ID and
#                    NOTARY_ISSUER. The release workflow sets these three.
#   NOTARY_PROFILE   without NOTARY_KEY, the notarytool keychain profile (default: mac-apps)
set -euo pipefail

usage() {
  echo "usage: bash scripts/release-macos.sh <version> [--test]" >&2
  exit 2
}

fail() {
  echo "release-macos.sh: $1" >&2
  exit 1
}

[ $# -ge 1 ] && [ $# -le 2 ] || usage
version=${1#v}
test_build=false
if [ $# -eq 2 ]; then
  [ "$2" = --test ] || usage
  test_build=true
fi
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] || fail "'$1' is not X.Y.Z or X.Y.Z-rc.N"

cd "$(dirname "$0")/.."
root=$PWD
out="$root/build/release"
app="$out/derived/Build/Products/Release/AI Account Switch.app"
dmg="$out/AI-Account-Switch-$version-macos.dmg"
# Sparkle compares this number, so it must grow with each release, also between two candidates.
build_number=$(git rev-list --count HEAD)
repository=https://github.com/rrgmc/ai-account-switch
sparkle_private_key=${SPARKLE_PRIVATE_KEY:-}
sparkle_public_key=${SPARKLE_PUBLIC_KEY:-}
# The programs that this script starts don't get the private key.
unset SPARKLE_PRIVATE_KEY SPARKLE_PUBLIC_KEY

notary() {
  if [ -n "${NOTARY_KEY:-}" ]; then
    xcrun notarytool "$@" --key "$NOTARY_KEY" --key-id "${NOTARY_KEY_ID:?}" --issuer "${NOTARY_ISSUER:?}"
  else
    xcrun notarytool "$@" --keychain-profile "${NOTARY_PROFILE:-mac-apps}"
  fi
}

# Check the keys, the identity and the notary credentials before the build, not after it.
if $test_build; then
  scheme=ai-account-switch-test
  identity=-
  # With the hardened runtime, an app that is signed ad hoc can't load Sparkle.
  sign_options=(--force --sign -)
  feed_url=
  sparkle_public_key=
else
  scheme=claude
  # GitHub sends this address to the latest release, which is never a prerelease.
  feed_url=$repository/releases/latest/download/appcast.xml
  [ -n "$sparkle_private_key" ] || fail "SPARKLE_PRIVATE_KEY is empty, so the update can't be signed"
  [ -n "$sparkle_public_key" ] || fail "SPARKLE_PUBLIC_KEY is empty, so the app couldn't update itself"
  [ "$(swift scripts/sparkle-public-key.swift <<< "$sparkle_private_key")" = "$sparkle_public_key" ] \
    || fail "SPARKLE_PUBLIC_KEY doesn't belong to SPARKLE_PRIVATE_KEY"
  identity=${SIGN_IDENTITY:-$(security find-identity -v -p codesigning \
    | sed -n 's/.*"\(Developer ID Application: .*\)"$/\1/p' | head -1)}
  [ -n "$identity" ] || fail "the keychain has no Developer ID Application identity"
  sign_options=(--force --timestamp --options runtime --sign "$identity")
  notary history > /dev/null || fail "the notary credentials don't work"
fi

swift test --package-path Core

rm -rf "$out"
mkdir -p "$out"
xcodegen --spec App/project.yml
xcodebuild -project App/AIAccountSwitch.xcodeproj -scheme AIAccountSwitch -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$out/derived" -quiet \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
  MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build_number" \
  CLAUDE_LINK_SCHEME="$scheme" \
  SPARKLE_FEED_URL="$feed_url" SPARKLE_PUBLIC_KEY="$sparkle_public_key" build

# The build is a candidate for the scheme's links as soon as macOS registers it. Take it out again.
unregister() {
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
    -u "$app" > /dev/null 2>&1 || true
}
trap unregister EXIT

plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$app/Contents/Info.plist"; }
[ "$(plist CFBundleShortVersionString)" = "$version" ] || fail "the app has the wrong version"
[ "$(plist CFBundleURLTypes:1:CFBundleURLSchemes:0)" = "$scheme" ] || fail "the app has the wrong link scheme"
[ "$(plist SUFeedURL)" = "$feed_url" ] || fail "the app has the wrong feed address"
[ "$(plist SUPublicEDKey)" = "$sparkle_public_key" ] || fail "the app has the wrong public key"

# Sign from the inside out. Sparkle's own programs come signed ad hoc, and the notary accepts
# only a Developer ID. Downloader.xpc keeps its entitlements, as Sparkle asks.
sparkle="$app/Contents/Frameworks/Sparkle.framework"
codesign "${sign_options[@]}" "$sparkle/Versions/B/XPCServices/Installer.xpc"
codesign "${sign_options[@]}" --preserve-metadata=entitlements "$sparkle/Versions/B/XPCServices/Downloader.xpc"
codesign "${sign_options[@]}" "$sparkle/Versions/B/Autoupdate"
codesign "${sign_options[@]}" "$sparkle/Versions/B/Updater.app"
codesign "${sign_options[@]}" "$sparkle"
codesign "${sign_options[@]}" --entitlements App/Generated/AIAccountSwitch.entitlements "$app"
codesign --verify --deep --strict "$app"

staging="$out/dmg"
mkdir "$staging"
ditto "$app" "$staging/AI Account Switch.app"
ln -s /Applications "$staging/Applications"
hdiutil create -quiet -volname "AI Account Switch" -srcfolder "$staging" -format UDZO "$dmg"
rm -rf "$staging"

if $test_build; then
  echo "Test disk image, not notarized: $dmg"
  exit 0
fi

codesign --force --timestamp --sign "$identity" "$dmg"

# One submission covers the disk image and the app in it. notarytool can exit with 0 for a rejected
# submission, so read the status.
result=$(notary submit "$dmg" --wait --output-format json) || true
if [ "$(plutil -extract status raw -o - - <<< "$result" 2> /dev/null)" != Accepted ]; then
  echo "$result" >&2
  id=$(plutil -extract id raw -o - - <<< "$result" 2> /dev/null) && notary log "$id" >&2 || true
  fail "Apple didn't notarize the disk image"
fi

# Apple's ticket server sometimes drops the connection.
for attempt in 1 2 3 4 5; do
  if xcrun stapler staple "$dmg"; then break; fi
  [ "$attempt" -lt 5 ] || fail "could not staple the ticket"
  sleep 30
done
spctl --assess --type open --context context:primary-signature --verbose "$dmg"
echo "Notarized disk image: $dmg"

# A prerelease finds later updates, but no copy is updated to it.
if [[ "$version" == *-* ]]; then
  echo "No update feed, because $version is a prerelease"
  exit 0
fi

# After stapling, which changes the disk image.
updates="$out/updates"
mkdir "$updates"
cp "$dmg" "$updates/"
awk -v v="$version" '
  /^## / { if (found) exit; if (index($0, "[" v "]")) { found = 1; next } }
  found { print }
' CHANGELOG.md > "$updates/$(basename "$dmg" .dmg).md"
SPARKLE_PRIVATE_KEY=$sparkle_private_key bash scripts/make-appcast.sh "$updates" \
  "$repository/releases/download/v$version" "$out/derived/SourcePackages/artifacts/sparkle/Sparkle/bin"
mv "$updates/appcast.xml" "$out/"
rm -rf "$updates"
echo "Update feed: $out/appcast.xml"
