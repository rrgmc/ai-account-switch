# AI Account Switch

A macOS menu bar app that gives each Claude desktop account its own app, and sends links to the right account. `docs/design.md` says what to build, stage by stage, and its decisions are settled. `docs/lessons-learned.md` says how Claude and macOS behave. Update both when you verify something new.

## Commands

```bash
swift test --package-path Core
xcodegen --spec App/project.yml     # after adding a file or changing project.yml
xcodebuild -project App/AIAccountSwitch.xcodeproj -scheme AIAccountSwitch -derivedDataPath build build
xcodebuild -project App/AIAccountSwitch.xcodeproj -scheme LinkTarget -derivedDataPath build build

APP="$PWD/build/Build/Products/Debug/AI Account Switch.app"
open -n -a "$APP" --args --demo                                # invented accounts, no other process
open -n -W -a "$APP" --args --demo --demo-render /tmp/windows  # a PNG of each window
open -n -a "$APP" --args --demo --demo-target "$PWD/build/Build/Products/Debug/Link Target.app"
```

- `--demo-folder <folder>` sets the demo's data folder. `--demo-choose <ID>` answers each chooser.
- Add a link before `--args` to test a link that starts the app.
- With `--demo-target`, the accounts are real processes of Link Target, which stands in for Claude and writes the links it receives to its data folder. The demo never triggers a permission prompt.
- Start the app with `open`. A program started directly from a terminal acts with the terminal's permissions.
- Read the log with `log show --last 5m --predicate 'subsystem == "com.rrgmc.ai-account-switch"'`.

## Structure

- `Core`: a Swift package without AppKit. It holds everything that can be tested without real processes, including `LinkCoordinator`, which takes a link from its arrival to its result.
- `App/Sources`: the app. `SystemRuntime` handles real processes, and `InventedRuntime` handles the demo's.
- `App/project.yml`: the Xcode project and the Info.plist files are generated from this. Don't commit them.

## Rules

- **Never log, show or save a full link.** Pass links as `RawLink`, which prints redacted, and read `.text` only to deliver. Never log the text of a macOS error. Test new paths with a recognizable fake code.
- **Never rebuild a link from parsed parts,** and compare links by bytes. Swift's `==` on strings isn't exact.
- **Never send a link to an account that the user or the link didn't choose.** Sign-in and unknown links always ask. A link of unusual form counts as unknown.
- **A process that can't be read is unknown,** and never the default account.
- **A Debug build is a demo by default,** because a link can start any build that macOS has registered. Only `AppEnvironment.live` may know the real apps and the real data folder. A Release build always uses the real accounts.
- `accounts.json` is a public format, described in the design. Private settings go in `PrivateSettings`, with a default for each new field.
- Use no modal dialogs, and don't poll for running apps.
- Everything specific to Claude goes in `SupportedApp`.
