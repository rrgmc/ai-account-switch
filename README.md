# AI Account Switch

A macOS menu bar app for people who use several Claude or ChatGPT desktop accounts on one Mac. It gives each account its own app, and it sends each link to the right account.

This is an unofficial app. Anthropic and OpenAI didn't make it and don't endorse it.

It is at an early stage. It finds your running accounts, creates new ones, and opens each from its own copy of Claude or ChatGPT with its own Dock icon. When the Dock opens a copy with the wrong account, the app corrects it. It delivers account links such as `ai-account-switch://open/work/claude://claude.ai/new`. If you turn it on in the settings, it also receives plain `claude://` and `codex://` links, and finds the right account or asks you. Support for ChatGPT is new, and not yet tested with real accounts. [Design](docs/design.md) says what is planned, and [Lessons learned](docs/lessons-learned.md) says how Claude, ChatGPT and macOS behave.

## Install

You need macOS 14 or later, on Apple silicon or Intel, and the Claude or ChatGPT desktop app.

1. Download the disk image (`.dmg`) of the newest version from [Releases](https://github.com/rrgmc/ai-account-switch/releases).
2. Open it, and drag AI Account Switch to Applications.
3. Start AI Account Switch. It has no Dock icon. Look for it in the menu bar, and follow the setup.

The app is signed and notarized. It looks for a new version once a day and shows it in the menu bar. You can turn that off in the settings. To install a new version, download it and replace the app.

## Use it with other programs

A program that opens Claude links can send each one to an account, if you can set the address that it opens. Choose "Copy account link" in the account's "…" menu, and add `/` and the place where that program puts the link.

For example, [High Raven](https://github.com/rrgmc/highraven) shows your Claude Code sessions and opens them in Claude. In its **Settings > App Links**, which comes with the version after 1.3.1, choose an account and type:

```text
ai-account-switch://open/work/{link}
```

Here `work` is the account's ID in AI Account Switch. Links with `default` go to your default account, whatever its ID is. That is the account of the original app, until you choose "Make default" for another account in the settings. Claude and ChatGPT each have a default account, and the link decides which one is meant.

## Build and test

You need macOS 14 or later, Xcode, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
# Test the library
swift test --package-path Core

# Build the app
xcodegen --spec App/project.yml
xcodebuild -project App/AIAccountSwitch.xcodeproj -scheme AIAccountSwitch -derivedDataPath build build

# Start it with invented accounts
open -n -a "$PWD/build/Build/Products/Debug/AI Account Switch.app" --args --demo
```

A Debug build always uses invented accounts, unless you start it with `--live`.

## Credits

[MultiClaude](https://github.com/QuentinCar0n/multiclaude) and [Juggler](https://madewithlove.com/about/playground/juggler/) gave ideas for this app. It contains no code from them.

## Licence

[MIT](LICENSE)

## Author

Rangel Reale (<realerangel@gmail.com>)
