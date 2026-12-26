# AI Account Switch

A macOS menu bar app that gives each Claude or ChatGPT desktop account its own app, and sends links to the right account. `docs/design.md` says what to build, stage by stage, and its decisions are settled. `docs/lessons-learned.md` says how Claude, ChatGPT and macOS behave. Update both when you verify something new. `README.md` is for people who use the app. `docs/building.md` is for people who build it.

Before writing or changing Swift code, read the [Swift guide](https://github.com/RangelReale/personal-ai-shared/blob/master/app-guides/swift.md). Add a lesson that other Swift apps can use there, and one about Claude or about account links to `docs/lessons-learned.md`.

## Commands

```bash
swift test --package-path Core
xcodegen --spec App/project.yml     # after adding a file or changing project.yml
xcodebuild -project App/AIAccountSwitch.xcodeproj -scheme AIAccountSwitch -derivedDataPath build build
xcodebuild -project App/AIAccountSwitch.xcodeproj -scheme LinkTarget -derivedDataPath build build    # both stand-ins

APP="$PWD/build/Build/Products/Debug/AI Account Switch.app"
open -n -a "$APP" --args --demo                                # invented accounts, no other process
open -n -W -a "$APP" --args --demo --demo-render /tmp/windows  # a PNG of each window
open -n -a "$APP" --args --demo --demo-target "$PWD/build/Build/Products/Debug/Link Target.app"
open -a "$APP" "ai-account-switch-test://claude.ai/chat/1"     # a plain link to the running demo

# Release, without becoming a candidate for the real links
xcodebuild -project App/AIAccountSwitch.xcodeproj -scheme AIAccountSwitch -configuration Release -derivedDataPath build LINK_SCHEMES=test build

# The release's disk image, signed ad hoc, not notarized, with the test schemes
bash scripts/release-macos.sh 0.1.0 --test
```

- `--demo-folder <folder>` sets the demo's data folder. `--demo-choose <ID>` answers each chooser. `--demo-settings links`, `accounts` or `general` opens that page. `--demo-setup` shows the first-run setup. `--demo-updates http://localhost:<port>/update.json` looks for a newer version there. Serve the file with `python3 -m http.server`.
- In the demo, `ai-account-switch-test://` takes the place of `claude://`, and `ai-account-switch-test-chatgpt://` that of `codex://`, also inside account links.
- `--demo-chatgpt-target "$PWD/build/Build/Products/Debug/ChatGPT Link Target.app"` is `--demo-target` for ChatGPT. Pass one or both. Delivery needs a permission from macOS, which only the user can give.
- `--demo-default-app` lets the demo change the default app of the test scheme in macOS. Without it, only an invented system changes. Link Target declares the test scheme too, so `open` without `-a` can start it.
- With `--demo-target`, `--demo-copies` gives each closed account a copy in the demo's own home folder. Start one with `open -n` and no arguments to test a correction. Afterwards, unregister the copies with `lsregister -u`.
- `--demo-terminal` lets the demo open real terminals, with a program that only writes its folder and variables to `terminal-events` in the data folder. Without it, no terminal opens.
- Add a link before `--args` to test a link that starts the app.
- With `--demo-target`, the accounts are real processes of Link Target, which stands in for Claude and writes the links it receives to its data folder, and what happened when to `events`. It doesn't quit while `refuses-to-quit` is there. The demo never triggers a permission prompt.
- Start the app with `open`. A program started directly from a terminal acts with the terminal's permissions.
- Read the log with `log show --last 5m --predicate 'subsystem == "com.rrgmc.ai-account-switch"'`.

## Structure

- `Core`: a Swift package without AppKit. It holds everything that can be tested without real processes, including `LinkCoordinator`, which takes a link from its arrival to its result, and `LinkReceiver`, which takes the Claude links and returns them. `AccountManager` creates and removes accounts and looks after the copies, `AccountOpener` opens accounts, and `StartCorrector` corrects starts from the Dock.
- `Core/Sources/CopyIcons`: draws and sets the icons of the copies. It needs AppKit, and it is in the package so that `swift test` covers it.
- `App/Sources`: the app. `SystemRuntime` handles real processes, and `InventedRuntime` handles the demo's. `SystemDefaultApps` and `InventedDefaultApps` do the same for the default app, `AppCopies` and `InventedCopies` for the copies, and `SystemLoginItem` and `InventedLoginItem` for the start at login, and `SystemTerminals` and `InventedTerminals` for the terminals.
- `App/project.yml`: the Xcode project and the Info.plist files are generated from this. Don't commit them.
- `App/AppIcon.icon`: the app icon, an Icon Composer document. Draw its layers as filled outlines, without strokes. The [lessons](docs/lessons-learned.md#app-icon) say why.
- `App/Assets.xcassets`: the menu bar icon, which repeats the symbols of the app icon. Change both together.
- `icon/ai-account-switch-256.png` and `docs/screenshots`: pictures of the app icon and of the demo's windows. The README shows them, and rrapps finds the icon by its name. After a change to an icon or a window, make them again as `docs/building.md` says.
- `site`: the website at https://rrgmc.github.io/ai-account-switch/. `.github/workflows/pages.yml` publishes it from `master`. Keep what it says in step with the README.
- `.github/workflows/ci.yml`: tests and builds on macOS for a pull request. Its `ignore` and `full-paths` say which files need which jobs. Update them when you add a folder. It must build only with the test schemes.
- `scripts/release-macos.sh`: tests, builds, signs and notarizes the disk image. A tag `vX.Y.Z` starts `.github/workflows/release.yml`, which runs it and publishes the GitHub release. The tag is the version. Without `--test`, the build declares `claude` and `codex`, so leave that to the workflow.
- The module `UpdateCheck` comes from [personal-ai-shared](https://github.com/RangelReale/personal-ai-shared) by tag, in `Core/Package.swift` and `App/project.yml`. Change its behaviour there. `Updates` in `Core` holds what is specific to this app.
- `changelog.d`: one fragment for each change that users notice. Don't edit `CHANGELOG.md`.

## Rules

- **Never log, show or save a full link.** Pass links as `RawLink`, which prints redacted, and read `.text` only to deliver. Never log the text of a macOS error. Test new paths with a recognizable fake code.
- **Never rebuild a link from parsed parts,** and compare links by bytes. Swift's `==` on strings isn't exact.
- **Give a terminal only the folder of a link,** quoted, and nothing else from it.
- **Never send a link to an account that the user or the link didn't choose.** Sign-in and unknown links always ask. A link of unusual form counts as unknown.
- **Never let a test build declare the `claude` or `codex` scheme.** macOS registers every build, and could then send it real links. Check the schemes in the built Info.plist.
- **Take the links only when the user asks, at our start, and after a start of Claude.** At other times only report who has them, so that two apps don't take them from each other in a loop.
- **Quit only a process that `AccountDirectory.accountStartedWrongly` accepts,** check it again just before, and never use force.
- **Change only copies in our own folder,** which `AppCatalog.isOwnCopy` decides, and nothing in their `Contents`. Never delete or move an account's folders.
- **Give no `UPDATE_MANIFEST_URL` to a Debug or `--test` build.** Only a release looks for a newer version.
- **A process that can't be read is unknown,** and never the default account.
- **A Debug build is a demo by default,** because a link can start any build that macOS has registered. Only `AppEnvironment.live` may know the real apps and the real data folder. A Release build always uses the real accounts.
- `accounts.json` is a public format, described in the design. Private settings go in `PrivateSettings`, with a default for each new field.
- Use no modal dialogs, and don't poll for running apps.
- Everything specific to Claude or ChatGPT goes in `SupportedApp`.
