# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/).

## [1.3.0] - 2026-12-26

### Added

- Links with a folder can open in Terminal, iTerm or Ghostty, with the `claude` or `codex` command of the account that you choose. Choose the terminal on the General page of the settings, and then hold Option (⌥) while you open such a link. Account links with `terminal` in place of `open` go straight to the terminal. For Ghostty, macOS asks once for permission to control it.

## [1.2.1] - 2026-12-24

### Fixed

- A new color or name shows at once on the account's icon in the menu and the settings. The Dock icon still changes after you quit the account.

## [1.2.0] - 2026-12-24

### Changed

- The whole icon of an account that you added now has the account's color, not only its badge. Accounts that you already have get the new icon while they are closed. macOS can ask you to allow this under App Management.
- The app's own windows show the badge with the color and letter on the accounts that use the original app too. Their Dock icon stays as it is.

## [1.1.0] - 2026-12-24

### Changed

- The Accounts settings show the account link of each account, with a button to copy it.

## [1.0.1] - 2026-12-24

### Changed

- The app icon and the menu bar icon have new symbols: a burst of dots and three linked rings.

### Fixed

- The settings window no longer flashes in front of other apps when a link opens.

## [1.0.0] - 2026-12-24

### Added

- ChatGPT accounts: each one gets its own copy of ChatGPT with its own Dock icon, and `codex://` links reach the right account. Turn on "Receive ChatGPT links" in the Links settings. This isn't tested with two signed-in ChatGPT accounts yet.

### Changed

- An account of the original Claude or ChatGPT app has the plain icon of that app in the lists, as in the Dock. Before, it had a circle with its color.

### Fixed

- The settings window stays in front after you answer the macOS question that "Allow…" opens.

## [0.4.0] - 2026-12-24

### Added

- Choose your default account in the Accounts settings. Account links with `default` go to it, as well as links with its own ID. Until you choose one, it is the account of the original Claude app. Only the default account can get the ID `default`.

## [0.3.0] - 2026-12-24

### Changed

- The menu bar icon shows the same symbols as the app icon.
- The app no longer installs updates by itself. It tells you in the menu bar when a new version is out, and the General page has its notes, a button to download it and one to skip it. Version 0.2.0 can't find this version, so install it yourself once.

### Fixed

- The Accounts page of the settings keeps its height when you choose another account. Before, its top could move under the toolbar.
- The list of accounts has no border around the chosen account any more when keyboard navigation is on in macOS.

## [0.2.0] - 2026-12-24

### Added

- Each Claude desktop account gets its own app, with its own name and Dock icon. When the Dock opens a copy with the wrong account, the app corrects it.
- Account links such as `ai-account-switch://open/work/claude://claude.ai/new` open in the account that they name.
- If you turn it on in the settings, the app also receives plain `claude://` links. It finds the right account or asks you.
- The menu bar menu shows your accounts, and the settings create, change and remove them.
- The app updates itself. It looks for a new version automatically and shows it in the menu bar, and the General page has a button to check now.
- The app has its own icon.
