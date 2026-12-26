# Design

AI Account Switch is a macOS menu bar app for people who use several Claude or ChatGPT desktop accounts on one Mac. It gives each account its own app, and it sends each link to the right account.

This document says what we will build. [Lessons learned](lessons-learned.md) says how Claude, Juggler and MultiClaude behave, and how sure we are of each fact. Stages 1 to 3 are built, and their tests with a real Claude have begun. Stage 4 is built, and isn't tested with signed-in ChatGPT accounts yet.

Most sections say "Claude", which came first. They apply to each [supported app](#supported-apps) with its own accounts, links, rules and permission.

## Decisions

Agreed on 23 December 2026:

| Topic | Decision |
| --- | --- |
| Name and licence | AI Account Switch, MIT |
| Source code | Written from scratch. MultiClaude and Juggler give ideas, not code |
| Bundle ID | `com.rrgmc.ai-account-switch`. Changing it later makes macOS ask for permissions again |
| Our app | A single narrow menu bar icon, with no Dock icon |
| Claude accounts | Each has its own copy of Claude, with its own icon and one Dock icon |
| Links with an account | Our own link type carries an account ID before the real link |
| Account IDs | Readable, such as `work` |
| Link chooser | A window of its own, which closes as soon as an account is picked |
| ChatGPT | Right after the first public release |
| Antigravity | [Left out](#other-apps) |

The rest of this document is the proposal that follows from these decisions. [Open points](#open-points) lists what still needs a test or an answer.

## Terms

- **Account:** one sign-in to one app, with its own folders.
- **App folder:** where the desktop app keeps its sign-in, connectors and browser sessions.
- **Code folder:** where Claude Code keeps its sessions, memory and settings.
- **Copy:** an account's own copy of `Claude.app`.
- **Claude link:** a link that starts with `claude://`.
- **Account link:** a link of our own, which names an account.

## Accounts

Each account has:

| Field | Example | Notes |
| --- | --- | --- |
| ID | `work` | Used in account links |
| Name | Work | Shown everywhere |
| App | `claude` | An entry in the [table of supported apps](#supported-apps) |
| Color and icon | Green, "W" | |
| App folder | `~/Library/Application Support/Claude-Work` | |
| Code folder | `~/.claude-work` | Always set, and always shown |

In this document, the default account is the one that uses the original `Claude.app`, `~/Library/Application Support/Claude` and `~/.claude`. Only in [account links](#account-ids) and in the settings, the user can choose another one as "default". The original is `Claude.app` in `/Applications` or `~/Applications`.

A folder that is the default one isn't passed when the account is opened, because Claude Code [keeps a file elsewhere](lessons-learned.md#two-folders-per-account) when its variable is set.

### Account IDs

- An ID has 1 to 32 lowercase letters, digits and hyphens. It starts with a letter or a digit.
- The app makes the ID from the account's name. When the ID is taken, it adds a number.
- IDs are unique across all apps. When an account of another app has the ID, the app's name is added before a number is tried, as in `work-chatgpt`.
- Renaming an account doesn't change its ID. The user can edit the ID, and the app warns that links with the old one will stop working.
- `default` in an account link means the account that the user marked as default, besides the account's own ID. Until the user marks one, it is the account of the original app. Each app has its own default account, and the app of the real link decides. The mark is a private setting, and it changes nothing for plain links.
- With no real link, `default` means the default Claude account, or the default ChatGPT account when there is no Claude account. Otherwise, open the default ChatGPT account by its own ID.
- Only the default account of the first app, Claude, can get the ID `default`. ChatGPT's gets `default-chatgpt`. While an account has that ID, no other can be marked, because links with its own ID would go elsewhere. When its ID changes, it stays the default one.
- The same ID can be used on several Macs, so that one link works on all of them.

### The accounts file

Other programs can find the accounts in `~/Library/Application Support/AI Account Switch/accounts.json`:

```json
{
  "version": 1,
  "accounts": [
    {
      "id": "work",
      "name": "Work",
      "app": "claude",
      "app_folder": "/Users/you/Library/Application Support/Claude-Work",
      "code_folder": "/Users/you/.claude-work"
    }
  ]
}
```

- Only our app writes the file. It replaces the whole file at once, so a reader never sees half of it.
- Paths are absolute. The file contains no secrets, and only the user can read it.
- Readers must ignore fields that they don't know. `version` changes only when an existing field changes its meaning.
- Private settings, such as rules and colors, are kept elsewhere.

## Account links

```text
ai-account-switch://open/<account ID>
ai-account-switch://open/<account ID>/<real link>
ai-account-switch://terminal/<account ID>/<real link>
```

The last form opens [a terminal](#terminals). For example:

```text
ai-account-switch://open/work/claude://claude.ai/epitaxy/local_1a-2b
```

Everything after the slash that follows the ID is the real link. It is passed on exactly as it came, so a program only adds a prefix and encodes nothing. Our app must therefore read the link as text, and not rebuild it from parsed parts. macOS keeps such a link unchanged when it parses it. (Tested with Foundation's `URL`; Qt isn't tested)

The link must be a valid URL. Terminal's `open` passes a valid one on unchanged, but it first encodes characters that a URL can't contain, such as a space, "ç" or a second `#`. (Tested)

macOS always sends these links to our app, so they work even when another tool receives the Claude links.

| Case | Result |
| --- | --- |
| The account is open | Deliver without asking |
| The account is closed | Open it, then deliver |
| There is no real link | Open the account, or bring it forward |
| No account has this ID | Say so, and show the chooser |
| The real link belongs to another app than the account | Say so, and show the chooser for that app |
| The real link is for signing in, or its kind is unknown | Show the chooser, with the named account preselected |
| The real link isn't of a supported app | Refuse it |

**Why sign-in links ask:** any web page can open our links. Without the question, a page could try to sign one of the user's accounts in to someone else's. Links of an unknown kind ask too, because they could be a new form of sign-in link.

### Links from other programs

A program can send its Claude links to the right account without knowing anything about our app. It needs one general setting: for each account, an address with a place for the link.

```text
ai-account-switch://open/work/{link}
```

"Copy account link" copies the part before `/{link}`. A program that prefers to find the accounts by itself can read [the accounts file](#the-accounts-file).

[High Raven](https://github.com/rrgmc/highraven) has such a setting, in **Settings > App Links**, from the version after 1.3.1. Opening a real session through it isn't tested yet. It chooses the address by the Claude account that a session is signed in to. The code folder isn't enough for that, because a session of the desktop app can use another account than its folder. When our app isn't installed, High Raven opens the plain Claude link.

## Claude links

macOS sends every Claude link to one app. Receiving them is optional, and the user turns it on. Our app then:

- becomes the default app for `claude://`, and does so again a few seconds after each start of Claude, because Claude takes the links back
- remembers which app had the links before, and returns them when the user turns this off or quits
- shows a warning when another app has the links

### Kinds of link

The [table of link kinds](lessons-learned.md#kinds-of-link) says what each link is for. The rules use these groups:

| Group | Default rule | Can be changed |
| --- | --- | --- |
| Sign-in and connectors | Ask | No |
| Unknown | Ask | No |
| Chats and projects | Ask | Yes, to one account |
| Claude Code sessions | The account that has the session | Yes, to ask or to one account |
| Cowork | Ask | Yes, to one account |

### Choosing the account

The first rule that applies decides:

1. Only one account of that app exists: use it.
2. The link is for signing in, or its kind is unknown: ask.
3. The user saved an account for this group: use it.
4. The link is for a Claude Code session, and exactly one account has that session: use it.
5. Otherwise: ask.

When we ask, one account is preselected, with its reason:

- **Sign-in and connector links:** the account that was in front when a browser last came forward. We forget this after 15 minutes. It is a guess, so we always ask.
- **Other links:** the same account, because a connector sign-in can [come back as another kind of link](lessons-learned.md#connector-sign-in). When there is none, or when the link was opened in an app that is no browser, the account used last.

The first guess is wrong when the user looks at another account and then goes back to the browser.

This decision is a function without side effects. Its input is the link's group, the accounts, which are open, the saved rules and the account to preselect. Its output is send, open then send, ask, or refuse.

### Terminals

Some links name a folder to work in. The user can open it in a terminal, with the account's command-line program, in place of the desktop app. Agreed on 26 December 2026:

- **Setting:** the General page offers "None", which is the default, and the installed ones of Terminal, iTerm and Ghostty. With "None", nothing here applies.
- **Which links:** `claude://code/new` with `folder`, and `codex://threads/new` and `codex://new` with `path`. The link must name exactly one absolute path, and the folder must exist on this Mac. No other link offers a terminal.
- **Chooser:** each account has a button for the terminal. A click on the account itself opens the desktop app. The T key opens the highlighted account in the terminal. The buttons are off while "Remember for…" is checked, because a rule always means the desktop app.
- **Option key:** when the user holds it while the link arrives, the chooser always appears, also with one account, a saved rule or an account link. Without it, links go where they went before.
- **Terminal link:** `ai-account-switch://terminal/<account ID>/<real link>` opens the terminal without asking. Without a usable folder or a chosen terminal, the app says so and opens nothing.
- **Safety:** any web page can open these links. The terminal therefore gets only the folder, never another part of the link, such as a message.

The terminal runs a `.command` file, so no permission to control it is needed. Ghostty asks the user about each such file, and this can't be turned off. The app therefore opens Ghostty's window through its scripting, and macOS asks once for permission. Without the permission, or with a Ghostty before 1.3.0, it opens the file.

The file is in the user's temporary folder, only the user can read it, and it deletes itself when it runs. It holds the folder and never the link. It starts the user's shell, because only that knows where the program is. After the shell's settings have loaded, it sets the account's code folder, or removes the variable for the default folder. It also removes the variables that would sign the program in to another account.

### Delivering

- Send the link to the chosen process only, as an "open URL" Apple Event. Then bring that account forward.
- Just before sending, check that the process is still running and is still that account.
- For a closed account, open it, wait until it is ready, and then send.
- When delivery fails, say so and name the account. Never try another account.
- Keep waiting links in memory only. Ignore an exact copy of a waiting link.

### Privacy

- Never log or show a full link, or the folder in it. For a recognized link, log its kind, such as "chat". For any other link, log only the scheme and the host. The path can contain an ID.
- Keep links out of notifications, crash reports and the clipboard. The exception is "Copy account link", which copies a link without a real link inside it.

## Claude apps and the Dock

Each account except the default one has a copy of `Claude.app`, made with `clonefile`. Its icon is a Finder custom icon: the original icon with the account's color as its background, a white symbol, and a badge with the first letter of the account's name. A badge alone was too hard to see at small sizes. Orange is more yellow on the icon, and is the last color that we suggest, because Claude's own icon is orange. Nothing inside the copy changes, so Anthropic's signature stays valid.

The copies are in `~/Applications/AI Account Switch`, with names such as `Claude Work.app`. The user can find them there with Finder and Spotlight. A copy in any other place belongs to another tool, and we never change or correct it. Renaming an account doesn't rename its copy, so that its icon can stay in the Dock.

### Correcting a start from the Dock

The Dock can't tell a copy which folders to use, so the copy opens the default account's data. The same happens when Claude restarts itself after an update. Our app corrects this:

1. A Claude starts from one of our copies, without that account's app folder in its arguments.
2. Our app quits it, and waits until it has stopped.
3. Our app opens it again with both folders.

Rules:

- If the arguments can't be read, do nothing. That isn't proof of a wrong start.
- After two corrections of one account within a minute, stop and tell the user.
- Never correct a copy that another tool made. Juggler corrects its own.
- Quit it as the user would, and never by force. If it still runs after 15 seconds, say so.
- Don't quit a wrong start that is more than two minutes old, because the user may be working in it. Say so, and correct it when the user clicks the account.

This works only while our app is running, so the app offers to start at login. We chose this over a separate launcher app, which would show a second Dock icon while the account is open.

### Updates of Claude

When the original `Claude.app` is newer than a closed copy, make the copy again and set its icon. Never replace a copy that is running.

We look 10 seconds after an account closes, and again just before one opens. The new copy is made under a temporary name, and then changes places with the old one in one step. When this fails, the account opens from the old copy.

## App icon

The app icon shows two invented symbols, a burst of dots and three linked rings, with two arrows that run in a circle between them. The background is split into orange and green. The symbols suggest AI apps, and must stay clearly different from the logos of real companies.

The menu bar shows the same symbols in a single color, with fewer dots and thicker lines, so that they stay clear at 18 points.

## Screens

### Menu bar panel

- The icon shows the symbols of the app icon in a single color, without the background and with no text. It changes to a warning or update symbol only when something needs the user, such as another app taking the Claude links, or when an update is available. A problem comes before an update.
- The panel lists the accounts, each with its icon, name and state: in front, open or closed. The icons of our copies are drawn from the chosen color and name, so a change shows at once. The Dock shows it after the account closes, because we never change a copy that is running. The original app gets the badge too in our own windows, but not in the Dock, because we never change the original. An app that another tool made gets a circle with the account's color, because it can look like the original.
- A click on an account opens it or brings it forward, and always closes the panel.
- A "…" menu on each account has "Copy account link", "Settings" and "Quit".
- Below the accounts, the panel says whether we receive Claude links, and what happened to the last link, such as "chat, sent to Work".
- When an update is available, the panel says so, and "Show update…" opens the General page.

### Link chooser

- It is a floating window of its own. It never opens the settings window or brings it forward. If a link starts our app, only the chooser appears. The settings and the setup also give up the keyboard while another app is active, because macOS would raise them for a moment with each link.
- The title says what the link is for, such as "Finish connecting a connector".
- It lists the accounts of the link's app, open ones first. Closed ones say "Closed, opens first".
- The preselected account is highlighted, with its reason.
- One click on an account sends the link and closes the window. So does the account's number key.
- The arrow keys move the highlight, and Return sends to the highlighted account. Escape and "Cancel" drop the link.
- The keyboard is ignored for a moment after the window appears, so that a Return typed in another app doesn't send the link.
- For links whose rule can be changed, a "Remember for chats" checkbox saves the choice.
- Only one chooser is open at a time. It says how many links are waiting, and the next link gets a new chooser.

### Messages

After a choice, a small message says what happened:

| Message | Stays until |
| --- | --- |
| Sent to Work | A few seconds pass |
| Opening Client… | The link is sent, or fails |
| Client didn't get the link | The user closes it |

### Settings window

- **Accounts:** name, ID, color, Dock icon and both folders of each account, and which one is the default for account links, with its account link, and buttons to copy that link and show the folders. The page also creates and removes accounts. Removing one moves our own copy to the Trash and never touches the folders. The page has a constant height, and the details scroll.
- **Links:** which app receives the Claude links, and the rule of each group.
- **General:** start at login, permission to control Claude, the [terminal](#terminals) for links with a folder, and check for updates. When a newer version is known, the page shows its notes and the buttons "Download…" and "Skip this version". Turning off start at login warns that Dock icons may then open the wrong account.

### First-run setup

Every step can be skipped and done later in Settings:

1. Review the accounts that were found.
2. Start at login.
3. Allow our app to control Claude. The text explains why before macOS asks.
4. Receive Claude links. The text says that this is optional, and names the app that has them now.

Until the user finishes or closes the setup, the panel has a "Finish setup…" button.

## Supported apps

Everything specific to one app is in one table, so that another app can be added later:

| | Claude | ChatGPT |
| --- | --- | --- |
| Bundle ID | `com.anthropic.claudefordesktop` | `com.openai.codex` |
| App folder | `--user-data-dir` argument | `CODEX_ELECTRON_USER_DATA_PATH` variable, and the same folder as `--user-data-dir` |
| Default folders | `~/Library/Application Support/Claude`, `~/.claude` | `~/Library/Application Support/Codex`, `~/.codex` |
| Code folder | `CLAUDE_CONFIG_DIR` variable | `CODEX_HOME` variable |
| Links | `claude://` | `codex://` |
| Kinds of link | [Listed](lessons-learned.md#kinds-of-link) | [Listed](lessons-learned.md#chatgpt-links) |

With accounts of more than one app, the panel and the Accounts page group them by app, and the Links page has a switch between the apps. Somebody who uses one app sees nothing of the other.

ChatGPT's links have these groups:

| Group | Default rule | Can be changed |
| --- | --- | --- |
| Sign-in and connectors | Ask | No |
| Unknown | Ask | No |
| New and shared chats | Ask | Yes, to one account |
| Existing chats | The account that has the chat | Yes, to ask or to one account |

Links that install something, pair a device or join a team count as unknown, so they always ask.

### Other apps

Antigravity is left out. Its sign-in may be shared by all copies of the app, and running several accounts at once may not be welcome to Google. [Lessons learned](lessons-learned.md#antigravity) has the details.

## Building it

- **Language:** Swift, with AppKit for system features and SwiftUI for the windows.
- **System:** macOS 14 or later, because of the call that brings another app forward.
- **Structure:** a library holds the link parser, the kinds of link, the decision and the waiting list. It doesn't depend on AppKit, and it has unit tests. The app holds the rest.
- **No modal dialogs** for links, because they hold up other work.
- **Distribution:** signed with a Developer ID and notarized, outside the Mac App Store. The store's sandbox would stop us from controlling Claude and reading its arguments. A version tag starts the release workflow, which builds a disk image for Apple silicon and Intel and publishes it on GitHub. Tested with 0.1.0-rc.2 and 0.2.0: Gatekeeper accepts the disk image and the app.
- **Updates:** the app says when a [newer version](#newer-versions) is out, and the user installs it.
- **Demo mode:** invented accounts, for screenshots and interface tests.

### Newer versions

The app uses the module `UpdateCheck` of [personal-ai-shared](https://github.com/RangelReale/personal-ai-shared), whose [contract](https://github.com/RangelReale/personal-ai-shared/blob/master/spec/update-check/README.md) says how a check works. Until 0.2.0, Sparkle installed the updates. We replaced it, so that this app works like our other apps and needs no update keys.

- **Manifest:** each GitHub release has a file `update.json` with its version, its section of `CHANGELOG.md` and its download. The release workflow writes it. The app reads it from `https://github.com/rrgmc/ai-account-switch/releases/latest/download/update.json`. GitHub sends this address to the latest release, which is never a prerelease. The repository must be public for this.
- **When:** at the start and then every hour, the app looks whether 24 hours have passed since the last successful check. "Check now" always checks.
- **Notice:** the app never opens a window for a new version, because that could take the keyboard while a link is on its way. The menu bar shows the version until the user installs or skips it. The app keeps the last manifest, so the notice comes back after a new start. The General page also shows a skipped version.
- **Installing:** "Download…" opens the disk image in the browser. The user replaces the app.
- **Failures:** an automatic check that fails only writes a line to the log. "Check now" says that it failed.
- **Other builds:** Debug builds and `--test` releases have no address and never look. `--demo-updates` gives a demo an address on `http://localhost`.

## Stages

### 1. Account links

Find the accounts, write `accounts.json`, and deliver account links. Juggler can keep running and receiving Claude links. The chooser has a basic form here, for the links that ask.

Accounts are found from the running Claude processes, and remembered with the app that they were opened from. A closed account can therefore be opened again from its existing copy.

Built, and tested with invented accounts and a stand-in app:

- The library, with every row of the [account links](#account-links) table.
- The panel, the basic chooser and the messages. The default account gets the name "Default", and the others get a name from their app folder.
- Finding and opening accounts, and receiving account links, also when a link starts our app.
- Delivery. macOS asks before our app may send a link to another app.
- The wait for a closed account: until macOS reports that the app has started, and then 3 seconds. Half a second was [too short](lessons-learned.md#after-the-choice).

With a real Claude, an account link opened a new chat in the right account. Our app was closed, and the link started it.

Test:

- [ ] A link delivered to a real Claude opens the right session. Note what macOS asks. Links open the right session. We still have to note the text of the permission prompt.
- [x] Links from a browser, from Terminal and from a Qt app arrive unchanged. Claude showed the text of a link from Chrome with encoded characters correctly. Session links from High Raven, a Qt app, opened a session of each account in the right one.
- [x] A link to a closed account arrives. Measure how long Claude needs to be ready, and look for a better signal than a fixed wait. Half a second after macOS reported the start, Claude opened without the text of a "new chat" link. With 3 seconds, the text arrived. We found no better signal.
- [x] The account comes forward from another Space. macOS switched to its Space.
- [x] Links with a made-up code leave no trace of the code in the log. A cancelled sign-in link left none in the system log or in our data folder, and the text of a delivered link wasn't in our app's log.

### 2. Claude links

Receive Claude links, choose the account, and complete the chooser, the messages and the Links page. Turn off link routing in Juggler while testing.

Built, and tested with invented accounts, a stand-in app and a test scheme in place of `claude`:

- Taking the links and returning them, also after a crash. We take them again 6 and 15 seconds after a start of Claude, and only from Claude. When another app takes them, the icon, the panel and the Links page say so, and the user decides.
- The five rules, the saved rules, and the account to preselect with its reason. Rule 1 doesn't apply while a Claude is open that we can't match to an account, because it could be a second one.
- Finding a session's account in the files that Claude Code writes for running sessions. When the search isn't complete within a second, we ask.
- The complete chooser. "Remember" appears only for plain Claude links, because an account link doesn't use the rules.
- The settings window, with the Links and Accounts pages.

With a real Claude, connector sign-ins arrive as Claude links, so this stage can stay as it is. A sign-in that was started with a Claude Code session open came back as a [link to that session](lessons-learned.md#connector-sign-in). It therefore went to the right account by rule 4, without a question.

Test:

- [x] A real connector sign-in arrives as a Claude link, and finishes in the chosen account. If connector sign-ins don't arrive as Claude links, stop and rethink this stage. Tested twice with a session open.
- [x] A connector sign-in that was started outside a session, such as in Claude's settings. Note the kind of link, and whether we ask. It came back as a "new chat" link. We asked, the right account was preselected, and the connector was connected.
- [ ] A connector link sent to the wrong account. Use a connector that is easy to disconnect.
- [ ] The account preselected for sign-ins is the right one. Record this for a few days of normal use.
- [x] A link that isn't a sign-in also preselects the account that was in front before the browser. Tested with a "new chat" link: Default was in front, then Chrome, then Personal. Default was preselected.
- [x] The links return to the previous app when our app quits. They went back to Juggler, and our app took them again at its next start.
- [x] The chooser appears without bringing the settings window forward, and the focus then moves to Claude. Tested with the settings window open and another account in front. Claude accepted typing without a click.

### 3. Account management

Create accounts and copies, set icons, correct starts from the Dock, refresh copies after Claude updates, and take over accounts from Juggler. The first public release follows.

Built, and tested with invented accounts, a stand-in app and small signed apps:

- Creating accounts. The ID and the folders follow the name until the user edits them. We refuse a folder that another account uses, and one inside or around it. A failure leaves no account and no copy.
- Making, refreshing and marking the copies. We check the signature of each new copy before we use it. When macOS refuses the icon, the account still gets its copy, and the Accounts page says what to do.
- Making a deleted copy again, just before its account opens.
- Correcting starts from the Dock. With the stand-in, the wrong window was visible for 29 to 82 ms, and the right one appeared about 0.3 seconds later, or 0.5 seconds when the copy was also refreshed.
- Taking over an account. This is for any account that opens from an app we didn't make, and only while the account is closed.
- Removing an account, except the default one, because the original Claude would add it again.
- The General page and the first-run setup. Closing the setup skips the other steps.
- The check for a [newer version](#newer-versions). It is on by default, in a release only.

The login item and the App Management permission aren't tested yet.

The check for a newer version is tested in demo mode with a manifest on the same Mac, and with releases on GitHub. An installed 0.4.0 offered 1.0.0. After the user replaced the app, the accounts and the settings were as before.

Test:

- [x] A start from the Dock is corrected. Note how long the wrong account is visible, both while the default account is open and while it is closed. Tested once each with starts from Finder, which pass no arguments either. No wrong window was seen. The account was started again after 0.7 seconds with the default account open, and after 1.2 seconds with it closed. The default account stayed signed in.
- [ ] Claude updates itself while an account is open, and the account comes back with its folders and icon.
- [x] An account taken over from Juggler keeps its sign-in, connectors and Claude Code sessions. Tested with 0.3.0 and one account. Both folders, the settings and all sessions were the same afterwards, and an old session opened.
- [x] `codesign --verify` passes on each copy. Tested with a copy of Claude for a new account. With `--strict` it fails, because of the Finder information that holds the icon.
- [x] A disk that isn't APFS gives a clear message. Tested with an HFS+ disk image.

Before the release:

- [x] Make the repository public.
- [x] Describe the app as unofficial. The README does.
- [x] Credit MultiClaude and Juggler in the README.

Later, and not a condition for the release:

- [x] Check the terms of Anthropic and OpenAI on using several accounts, and their rules on using their names. [Lessons learned](lessons-learned.md#terms-and-names) has the result.

### 4. ChatGPT

Add ChatGPT to the table of supported apps, with its kinds of link.

Built, and tested with invented accounts and a second stand-in app:

- Each app has its own links to receive, last used account, account before the browser and permission. A process of one app that we can't match to an account doesn't affect the other app's links.
- Finding a chat's account by the names of the files in its code folder. This also finds closed chats. When the search isn't complete within a second, we ask.
- With real processes of the stand-in: reading both folders from the environment, choosing the account of a link, finding the account of a chat, and correcting a start without folders. Handing over the link wasn't tested, because macOS had not allowed this build to do it. The code for it is the same as for Claude.

Tested with a real ChatGPT:

- The original ran twice at the same time with empty folders, opened with the settings that this app passes. It wasn't signed in, and this app didn't open it.
- With this app, the existing account was found as `default-chatgpt`, a second account was created and opened from its own copy, and macOS gave the permission to send links.

We have only one ChatGPT account, so the open tests wait for somebody who has two. They aren't a condition for a release.

Test:

- [ ] Two ChatGPT accounts run at the same time and stay signed in. Two ran at the same time without a sign-in.
- [x] We can read a running ChatGPT's folders from its environment. Our code matched each of the two processes to its folders.
- [ ] A `codex://` link reaches the chosen account, also when the account is closed. Check that 3 seconds are enough. A "new chat" link opened a closed account and was sent to it after 7 seconds. The account wasn't signed in, so we couldn't see whether the text arrived.
- [ ] A connector sign-in finishes in the chosen account.
- [ ] A link to an existing chat finds its account. This checks the names of the chat files.
- [ ] A start from the Dock is corrected, also while the default account is open. ChatGPT might hand such a start over to the open default account and quit, and then we see nothing to correct.
- [ ] ChatGPT updates itself while an account is open, and the account comes back with its folders and icon.

### 5. Terminals

Built, and tested with invented accounts:

- [x] Terminal, iTerm and Ghostty run the file with the account's code folder. A stand-in took the place of `claude` and `codex`.
- [x] A link from FavDir opened the chosen account in Ghostty, in the right folder.
- [x] Ghostty opens through its scripting, without its own question, when it wasn't running.
- [ ] The same while Ghostty is already open.
- [ ] The real `claude` and `codex` stay signed in with each account.

## Open points

- **Focus:** a floating chooser that doesn't bring our other windows forward may not be allowed to pass the focus to Claude. The code of stage 1 activates our app first, and then passes the focus on. With the stand-in this works, and the settings and the setup stay behind the app that the user came from. It isn't tested with Claude.
- **Finding a session's account:** Claude Code lists running sessions in `sessions/<pid>.json` in its code folder, with the IDs that the links use. This format isn't documented. The search worked with real files for sessions that are running. We ask about the others.
- **Saved rules and connectors:** a connector sign-in that was started in a chat comes back as a chat link. With a saved rule for chats, it goes to the saved account, which can be the wrong one. We can't tell these links from other chat links yet.
- **What counts as a browser:** some terminals and automation tools can open `https` links too. Switching from Claude to one of them can therefore change the account that is preselected for a sign-in.
- **Juggler taking the links back:** we don't know whether it does this while both apps run.
- **"Keep in Dock":** a button that adds an account's icon to the Dock was suggested, and isn't decided. The Accounts page explains how to do it by hand.
