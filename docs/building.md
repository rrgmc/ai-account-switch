# Building

This document says how to build, test and release AI Account Switch. [Design](design.md) says how the app works.

## What you need

- macOS 14 or later.
- Xcode 26 or later, because the app icon is an Icon Composer document. The app is built with Xcode 27.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen), which makes the Xcode project. Install it with `brew install xcodegen`.

## Build and test

Run the commands in the repository's main folder.

```bash
# Test the library
swift test --package-path Core

# Make the Xcode project, also after adding a file or changing App/project.yml
xcodegen --spec App/project.yml

# Build the app
xcodebuild -project App/AIAccountSwitch.xcodeproj -scheme AIAccountSwitch -derivedDataPath build build
```

## Start it

A Debug build is a demo. It shows invented accounts and never touches yours:

```bash
open -n -a "$PWD/build/Build/Products/Debug/AI Account Switch.app" --args --demo
```

- With `--live` in place of `--demo`, a Debug build uses your real accounts.
- In a Debug build, `ai-account-switch-test://` takes the place of `claude://`, and `ai-account-switch-test-chatgpt://` that of `codex://`. macOS therefore never sends it your real links.
- A Release build always uses the real accounts, and declares `claude://` and `codex://` unless you change it. To build one that macOS doesn't consider for your real links, add `LINK_SCHEMES=test` to the `xcodebuild` command.

[CLAUDE.md](../CLAUDE.md) lists the other options of the demo, the parts of the source code, and the rules for changes.

## Screenshots and the icon

The demo can write a picture of each window to a folder:

```bash
open -n -W -a "$PWD/build/Build/Products/Debug/AI Account Switch.app" --args --demo --demo-render /tmp/windows
```

The README and the website use these pictures, in a light and a dark form. After a change to one of these windows, copy them again:

| Picture | File in `docs/screenshots` |
| --- | --- |
| `panel-receiving` | `menu` |
| `accounts-new` | `new-account` |
| `chooser-chat` | `chooser` |

`icon/ai-account-switch-256.png` is the app icon as a picture. The README shows it, and other programs can find it there. After a change to `App/AppIcon.icon`, build the app and make the picture again:

```bash
iconutil -c iconset "build/Build/Products/Debug/AI Account Switch.app/Contents/Resources/AppIcon.icns" -o build/AppIcon.iconset
cp "build/AppIcon.iconset/icon_128x128@2x.png" icon/ai-account-switch-256.png
```

## Website

`site` holds the [website](https://rrgmc.github.io/ai-account-switch/). It has no build step. The script `scripts/site.sh` puts it together with the icon and the screenshots, which aren't copied in the repository. To see it on your Mac, run these commands and open `http://localhost:8000`:

```bash
bash scripts/site.sh build/site
python3 -m http.server --directory build/site
```

A push to `master` that changes the site, the icon or a screenshot starts the [Pages workflow](../.github/workflows/pages.yml), which publishes it.

## Continuous integration

The [CI workflow](../.github/workflows/ci.yml) tests `Core` and builds the app on macOS for each pull request that changes code. On `master`, and for a change to the workflows or the release's build, it also makes the test disk image. The branch `master` takes only pull requests whose check `CI result` passed.

## Release

A tag `vX.Y.Z` on `master` starts the [release workflow](../.github/workflows/release.yml). It runs the whole CI, tests and builds the app for Apple silicon and Intel, signs it, has Apple notarize it, and publishes the disk image on GitHub. The tag is the version.

To make a disk image on your Mac without a certificate, use `--test`. It is signed ad hoc, which means without an identity. It isn't notarized, and it declares the test links:

```bash
bash scripts/release-macos.sh 0.1.0 --test
```

The disk image goes to `build/release`.
