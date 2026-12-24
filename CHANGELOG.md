# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/).

## [0.2.0] - 2026-12-24

### Added

- Each Claude desktop account gets its own app, with its own name and Dock icon. When the Dock opens a copy with the wrong account, the app corrects it.
- Account links such as `ai-account-switch://open/work/claude://claude.ai/new` open in the account that they name.
- If you turn it on in the settings, the app also receives plain `claude://` links. It finds the right account or asks you.
- The menu bar menu shows your accounts, and the settings create, change and remove them.
- The app updates itself. It looks for a new version automatically and shows it in the menu bar, and the General page has a button to check now.
- The app has its own icon.
