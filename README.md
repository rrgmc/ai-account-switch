<img src="icon/ai-account-switch-256.png" width="96" height="96" alt="">

# AI Account Switch

Use several Claude desktop accounts on one Mac, side by side. AI Account Switch is a menu bar app that gives each account its own Claude app, and it opens each link in the right account.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/menu-dark.png">
  <img src="docs/screenshots/menu-light.png" width="322" alt="The menu, with the accounts Personal, Work and Client, and whether each one is open.">
</picture>

- **All accounts at once.** Each account stays signed in, with its own chats, connectors and Claude Code sessions.
- **One Dock icon for each account.** Each has the color and first letter of its account.
- **Links open in the right account.** When the app can't tell which account a link is for, it asks you.

This is an unofficial app. Anthropic didn't make it and doesn't endorse it. The screenshots show invented accounts.

## Install

You need macOS 14 or later, on Apple silicon or Intel, and the Claude desktop app.

1. Download the disk image (`.dmg`) of the newest version from [Releases](https://github.com/rrgmc/ai-account-switch/releases/latest).
2. Open it, and drag AI Account Switch to Applications.
3. Start AI Account Switch, and follow the setup. The app has no Dock icon. Look for it in the menu bar.

The setup shows the accounts that it found, and offers three settings. You can skip each one and change it later:

- **Start at login.** We recommend this. When you open an account from the Dock, Claude can start with the wrong account. AI Account Switch corrects this, but only while it runs.
- **Control Claude.** macOS asks you to allow this. The app needs it to pass links to Claude.
- **Receive Claude links.** This is optional. [Links](#links) says what it does.

## Add an account

1. Click the menu bar icon, and then **Settings**.
2. On the **Accounts** page, click **Add account**.
3. Type a name, such as Work, and choose a color. The app fills in the rest.
4. Click **Create account**, and then open the account. Claude asks you to sign in.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/new-account-dark.png">
  <img src="docs/screenshots/new-account-light.png" width="640" alt="The form for a new account, with its name, color, ID and two folders.">
</picture>

To keep an account in the Dock, open it, and choose **Options > Keep in Dock** from its Dock icon.

To open an account or bring it forward, click it in the menu.

When you remove an account, its copy of Claude goes to the Trash. Its folders stay on your Mac, with the sign-in and the sessions.

## Links

Web pages and other programs open Claude with links that start with `claude://`. macOS sends all of them to one app, whichever account they are for.

Turn on **Receive Claude links** on the **Links** page of the settings, and AI Account Switch chooses the account:

- A link to a Claude Code session opens in the account that has the session.
- For other links, the app asks you. For chats, projects and Cowork, you can save your answer.
- Links for signing in and for connectors always ask, because only you know which account they are for.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/chooser-dark.png">
  <img src="docs/screenshots/chooser-light.png" width="392" alt="The question for a chat link, with the accounts Personal, Work and Client, and the choice to remember the answer.">
</picture>

Click an account, or press its number.

### Links from other programs

An account link names the account that opens it. It works even when **Receive Claude links** is off. Only links for signing in and links of an unknown kind still ask. For example, this link starts a new chat in the account with the ID `work`:

```text
ai-account-switch://open/work/claude://claude.ai/new
```

If a program lets you set the address that it opens, you can send its Claude links to one account. Choose **Copy account link** in the account's "…" menu, and add `/` and the place where the program puts the link.

For example, [High Raven](https://github.com/rrgmc/highraven) shows your Claude Code sessions and opens them in Claude. In its **Settings > App Links**, which comes with the version after 1.3.1, choose an account and type:

```text
ai-account-switch://open/work/{link}
```

Links with `default` in place of the ID go to your default account. That is the account of the original Claude app, until you click **Make default** for another account in the settings.

## Update

The app looks for a new version once a day and shows it in the menu bar. You can turn this off on the **General** page of the settings. To install a new version, download it, quit AI Account Switch, and drag the new version to Applications.

The [changelog](CHANGELOG.md) says what changed in each version.

## Help and development

Report a problem or ask a question in [Issues](https://github.com/rrgmc/ai-account-switch/issues). Leave out the text of your links, because a link can contain a sign-in code.

- [Building](docs/building.md) says how to build and test the app.
- [Design](docs/design.md) says how the app works and what is planned.
- [Lessons learned](docs/lessons-learned.md) says how Claude and macOS behave.

## Credits

[MultiClaude](https://github.com/QuentinCar0n/multiclaude) and [Juggler](https://madewithlove.com/about/playground/juggler/) gave ideas for this app. It contains no code from them.

## Licence

[MIT](LICENSE)

## Author

Rangel Reale (<realerangel@gmail.com>)
