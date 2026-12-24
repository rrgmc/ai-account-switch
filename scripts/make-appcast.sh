#!/usr/bin/env bash
# Signs an update for Sparkle, and writes the signed update feed that offers it.
#
#   SPARKLE_PRIVATE_KEY=... bash scripts/make-appcast.sh <folder> <download address> <Sparkle's bin folder>
#
# The folder holds one disk image, and can hold a .md file of the same name with the release notes.
# The feed is <folder>/appcast.xml. The download address is the web folder of the disk image.
set -euo pipefail

fail() {
  echo "make-appcast.sh: $1" >&2
  exit 1
}

[ $# -eq 3 ] || fail "usage: bash scripts/make-appcast.sh <folder> <download address> <Sparkle's bin folder>"
folder=$1
address=${2%/}/
bin=$3
feed="$folder/appcast.xml"
[ -n "${SPARKLE_PRIVATE_KEY:-}" ] || fail "SPARKLE_PRIVATE_KEY is empty"
# Only the two commands below get the key, on their standard input.
key=$SPARKLE_PRIVATE_KEY
unset SPARKLE_PRIVATE_KEY

images=("$folder"/*.dmg)
[ ${#images[@]} -eq 1 ] && [ -f "${images[0]}" ] || fail "$folder must hold one disk image"

rm -f "$feed"
"$bin/generate_appcast" --ed-key-file - --download-url-prefix "$address" --embed-release-notes \
  -o "$feed" "$folder" <<< "$key"
# It leaves an unpacked copy of the app in a cache.
rm -rf "$HOME/Library/Caches/Sparkle_generate_appcast/$(shasum -a 256 "${images[0]}" | cut -d ' ' -f 1)"

# generate_appcast only warns when the app has another public key, and then leaves out the signature.
item() { xmllint --xpath "string(//item/enclosure/@*[local-name()='$1'])" "$feed"; }
signature=$(item edSignature)
[ -n "$signature" ] || fail "the update isn't signed. Does the app have the public key of this private key?"
"$bin/sign_update" --verify --ed-key-file - "${images[0]}" "$signature" <<< "$key" \
  || fail "the signature of the disk image is wrong"
"$bin/sign_update" --verify --ed-key-file - "$feed" <<< "$key" || fail "the feed isn't signed"
[ "$(item url)" = "$address$(basename "${images[0]}")" ] || fail "the feed has the wrong download address"
