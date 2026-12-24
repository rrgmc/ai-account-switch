#!/usr/bin/env bash
# Puts the website together: site/, the app icon and the README's screenshots.
#
#   bash scripts/site.sh <folder>
set -euo pipefail

[ $# -eq 1 ] || { echo "usage: bash scripts/site.sh <folder>" >&2; exit 2; }
root=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$1/screenshots"
cp -R "$root/site/." "$1/"
cp "$root/icon/ai-account-switch-256.png" "$1/icon.png"
cp "$root"/docs/screenshots/*.png "$1/screenshots/"
