# <img src="icon/ai-account-switch-256.png" width="40" height="40" align="top" alt=""> AI Account Switch

[Website](https://rrgmc.github.io/ai-account-switch/) · [Download](https://github.com/rrgmc/ai-account-switch/releases/latest)

Use several Claude or ChatGPT desktop accounts on one Mac, side by side. AI Account Switch is a menu bar app that gives each account its own app, and it opens each link in the right account.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/menu-dark.png">
  <img src="docs/screenshots/menu-light.png" width="322" alt="The menu, with three Claude accounts and two ChatGPT accounts, and whether each one is open.">
</picture>

- **All accounts at once.** Each account stays signed in, with its own chats, connectors and coding sessions.
- **One Dock icon for each account.** The accounts that you add have an icon in their own color, with their first letter.
- **Links open in the right account.** When the app can't tell which account a link is for, it asks you.

This is an unofficial app. Anthropic and OpenAI didn't make it and don't endorse it. The screenshots show invented accounts.

**ChatGPT is new.** It comes with version 1.0.0, and it isn't tested with two signed-in ChatGPT accounts yet. If you use two, please [say how it works for you](https://github.com/rrgmc/ai-account-switch/issues).

## Install

You need macOS 14 or later, on Apple silicon or Intel, and the Claude or ChatGPT desktop app.

1. Download the disk image (`.dmg`) of the newest version from [Releases](https://github.com/rrgmc/ai-account-switch/releases/latest).
2. Open it, and drag AI Account Switch to Applications.
3. Start AI Account Switch, and follow the setup. The app has no Dock icon. Look for it in the menu bar.

The setup shows the accounts that it found, and offers three settings. You can skip each one and change it later:

- **Start at login.** We recommend this. When you open an account from the Dock, its app can start with the wrong account. AI Account Switch corrects this, but only while it runs.
- **Control Claude** and **Control ChatGPT.** macOS asks you to allow this. AI Account Switch needs it to pass links to these apps.
- **Receive Claude links** and **Receive ChatGPT links.** This is optional. [Links](#links) says what it does.

## Add an account

1. Click the menu bar icon, and then **Settings**.
2. On the **Accounts** page, click **Add account**. If a menu opens, choose Claude or ChatGPT.
3. Type a name, such as Work, and choose a color. The app fills in the rest.
4. Click **Create account**, and then open the account. Claude or ChatGPT asks you to sign in.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/new-account-dark.png">
  <img src="docs/screenshots/new-account-light.png" width="640" alt="The form for a new account, with its name, color, ID and two folders.">
</picture>

To keep an account in the Dock, open it, and choose **Options > Keep in Dock** from its Dock icon.

To open an account or bring it forward, click it in the menu.

When you remove an account, its copy of the app goes to the Trash. Its folders stay on your Mac, with the sign-in and the sessions.

## Links

Web pages and other programs open Claude with links that start with `claude://`, and ChatGPT with links that start with `codex://`. macOS sends all links of one kind to one app, whichever account they are for.

Turn on **Receive Claude links** or **Receive ChatGPT links** on the **Links** page of the settings, and AI Account Switch chooses the account:

- A link to a Claude Code session, or to an existing ChatGPT chat, opens in the account that has it.
- For other links, the app asks you. For most kinds, such as chats, you can save your answer.
- Links for signing in, for connectors and of an unknown kind always ask, because only you know which account they are for.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/chooser-dark.png">
  <img src="docs/screenshots/chooser-light.png" width="392" alt="The question for a chat link, with the accounts Personal, Work and Client, and the choice to remember the answer.">
</picture>

Click an account, or press its number.

### Links from other programs

An account link names the account that opens it. It works even when the app doesn't receive the plain links. Links for signing in and of an unknown kind still ask. For example, this link starts a new chat in the account with the ID `work`:

```text
ai-account-switch://open/work/claude://claude.ai/new
```

If a program lets you set the address that it opens, you can send its links to one account. Copy the account link from the account's page in the settings, or choose **Copy account link** in its "…" menu. Then add `/` and the place where the program puts the link.

For example, [High Raven](https://github.com/rrgmc/highraven) shows your Claude Code sessions and opens them in Claude. In its **Settings > App Links**, which comes with the version after 1.3.1, choose an account and type:

```text
ai-account-switch://open/work/{link}
```

Links with `default` in place of the ID go to your default account. That is the account of the original app, until you click **Make default** for another account in the settings. Claude and ChatGPT each have a default account, and the link decides which one is meant.

### Open a folder in the terminal

Some links name a folder to work in, such as `claude://code/new?folder=/Users/you/project` for Claude and `codex://threads/new?path=/Users/you/project` for ChatGPT. You can open such a folder in a terminal, with the `claude` or `codex` command of the account that you choose:

1. On the **General** page of the settings, choose Terminal, iTerm or Ghostty.
2. Hold Option (⌥) while you open the link, until the app asks for the account.
3. Click the terminal symbol beside an account. To open the desktop app, click the account itself.

Without Option, the link opens as before. When the app asks for the account anyway, it shows the terminal symbols too.

A program can also open the terminal directly, with `terminal` in place of `open` in the account link:

```text
ai-account-switch://terminal/work/claude://code/new?folder=/Users/you/project
```

- The command must be installed. It can ask you to sign in once for each account.
- The terminal gets only the folder. A message in the link is left out.
- The command uses the account's own sign-in. API keys in your shell's settings, such as `ANTHROPIC_API_KEY`, are not passed on.
- For Ghostty, macOS asks once whether AI Account Switch may control it. If you refuse, Ghostty itself asks each time whether it may run the command.

## Update

The app looks for a new version once a day and shows it in the menu bar. You can turn this off on the **General** page of the settings. To install a new version, download it, quit AI Account Switch, and drag the new version to Applications.

The [changelog](CHANGELOG.md) says what changed in each version.

## Help and development

Report a problem or ask a question in [Issues](https://github.com/rrgmc/ai-account-switch/issues). Leave out the text of your links, because a link can contain a sign-in code.

- [Building](docs/building.md) says how to build and test the app.
- [Design](docs/design.md) says how the app works and what is planned.
- [Lessons learned](docs/lessons-learned.md) says how Claude, ChatGPT and macOS behave.

## Credits

[MultiClaude](https://github.com/QuentinCar0n/multiclaude) and [Juggler](https://madewithlove.com/about/playground/juggler/) gave ideas for this app. It contains no code from them.

## Licence

[MIT](LICENSE)

## Author

Rangel Reale (<realerangel@gmail.com>)
