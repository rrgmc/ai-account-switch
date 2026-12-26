# Lessons learned: several Claude desktop accounts on one Mac

These notes come from adding an account chooser to a fork of MultiClaude, using that fork beside Juggler, and reading how Claude handles its links. They are the starting point for this project: an app much like Juggler, with a better interface for routing callback links. [Design](design.md) says what we decided to build.

Checked on 23 December 2026 with macOS 27.3, Claude 19.56994.1, Juggler 0.5.3 and MultiClaude 1.13.1.

Each finding has a label, because Claude's internals can change in any release:

- **Tested**: we saw it happen.
- **Code**: read in Claude's shipped code or in MultiClaude's source, not tried.
- **Reported**: stated by Juggler's or MultiClaude's authors.
- **Idea**: a proposal for this project. Where it differs from [Design](design.md), follow the design.

## Main points

1. Running several accounts is easy. Returning a link to the right account is the hard part.
2. The account in front when a link arrives is often the wrong one. Preselect the account that was in front when the browser opened.
3. Tell the user what a link is for, such as "Finish connecting a connector", and not only that a link arrived.
4. Never send a link to an account the user didn't choose. It can carry a sign-in code.
5. An account needs two folders: one for the desktop app and one for Claude Code. If you forget the second, the Code tab shows another account's sessions.
6. A connector sign-in can come back as a link to the page where it started, such as a chat or a Claude Code session, and not as a special sign-in link. [More about this](#connector-sign-in).

## Running one account

### Two folders per account

| What | How to set it | Default |
| --- | --- | --- |
| Desktop app: login, connectors, browser sessions | `--user-data-dir=<folder>` argument | `~/Library/Application Support/Claude` |
| Claude Code: sessions, memory, settings | `CLAUDE_CONFIG_DIR` environment variable | `~/.claude` |

```bash
open -n -a "<copy of Claude>.app" --env CLAUDE_CONFIG_DIR="$HOME/.claude-work" --args --user-data-dir="$HOME/Library/Application Support/Claude-Work"
```

- `-n` is needed. Without it, `open` brings forward whichever Claude is already running. (Code)
- Juggler sets both folders. MultiClaude sets `CLAUDE_CONFIG_DIR` for the desktop app only when the account is in a group. An account moved from Juggler to MultiClaude would therefore use `~/.claude` in its Code tab. (Tested for Juggler; Code for MultiClaude)
- With `CLAUDE_CONFIG_DIR` set, Claude Code keeps `.claude.json` inside that folder. Without it, the file is beside `~/.claude`. Setting the variable to the default folder therefore changes where Claude Code looks. (Code, in Claude Code 2.1.356)
- An app opened with `NSWorkspace` gets the environment of the app that opens it, together with the variables that are passed. Remove any `CLAUDE_CONFIG_DIR` from your own environment first. (Tested)
- Always set both, and show both in the interface. When importing an account, read the values its running process uses.

### One copy of Claude per account

Both tools give each account its own copy of `Claude.app`, so that it can have its own Dock icon.

- Make the copy with `clonefile`. On APFS it is instant and shares disk space with the original. It fails on other file systems. (Tested with HFS+)
- Set the icon as a Finder custom icon. It is stored beside `Contents`, so Anthropic's signature stays valid. (Tested: `codesign --verify` passes on Juggler's copy)
- `renamex_np` with `RENAME_SWAP` exchanges two apps in one step on APFS, so the old copy works until the new one is in place. (Tested)
- Change nothing inside `Contents`. Even a new display name breaks the signature, and macOS then reports the app as damaged. The running app is therefore always called "Claude". (Reported)
- macOS protects an app once it has run. Changing its icon later needs the **App Management** permission. (Tested: Juggler's log shows a refusal) macOS didn't refuse this for copies of our stand-in, which is signed ad hoc. (Tested) Making a copy of Claude and setting its icon before its first start needed no permission. (Tested)
- Sign your app with a stable Developer ID. With ad hoc signing, macOS can treat each build as a new app and ask for permissions again.

### Finding the running accounts

- Every copy has the same bundle ID, `com.anthropic.claudefordesktop`. Read each process's arguments and match `--user-data-dir`. No argument means the default account.
- Resolve symbolic links and ignore letter case when comparing folders. Juggler had a bug here, fixed in 0.4.1. (Reported)
- `KERN_PROCARGS2` gives the arguments and environment of a process, also of one with the hardened runtime. For Apple's own programs it leaves the environment out. (Tested with small programs, not with Claude)
- React to app launch and quit notifications instead of polling.
- Before using a saved process ID, check that it is still running and is still Claude. macOS reuses process IDs.

### Launches without the account's folder

A copy started without its arguments opens the **default** account's data under the wrong icon. This happens in two ways:

- The user clicks the copy's icon in the Dock. The Dock can't pass arguments.
- Claude updates itself and restarts.

Juggler and MultiClaude both watch for this, quit the copy and reopen it correctly. (Tested: Juggler's log shows one such repair.) The repair works only while the tool is running, so Juggler's authors advise against starting accounts from the Dock.

`NSWorkspace.willLaunchApplicationNotification` comes before the app's first window, and its arguments can be read then. In our test, the wrong window was visible for less than 0.1 seconds. (Tested with a stand-in app) With Claude, no wrong window was seen, because the process stopped 0.4 to 0.9 seconds after we asked it to quit. The default account stayed signed in. (Tested twice)

**Idea:** offer a small launcher app for the Dock that starts the account with the right folders, even when our app isn't running. MultiClaude does this. While the account is open, the Dock then shows the running copy as a second icon. We decided against it for that reason, and correct the start instead, as Juggler does.

### Shared log

All accounts write to the same files in `~/Library/Logs/Claude`, so a log line doesn't say which account wrote it. (Tested)

Claude also reads a `CLAUDE_USER_DATA_DIR` environment variable. It sets the data folder and moves the logs into it. (Code) It could give each account its own log, but it isn't tried. An account started this way has no `--user-data-dir` argument, so other tools would take it for the default account.

## How links come back to Claude

### One app receives every link

macOS sends every `claude://` link to one default app. To route links, our app must be that app.

- **Claude takes the links back when it starts.** Take them again a few seconds after each Claude launch. MultiClaude waits about 6 seconds. (Reported)
- **Other tools compete.** Only one of Juggler, MultiClaude and this app can receive links. Show which app has them now, and warn when it isn't ours.
- **Give the links back to the previous app.** MultiClaude always gives them to Claude, even when Juggler had them before. Save the previous app and restore it when routing is turned off or the app quits. (Tested)
- **macOS doesn't tell us when the default app changes.** It doesn't announce the start of a menu bar app either, and such an app can take the links. We also look once a minute. (Tested with test apps)
- **Changing the default app needs no answer from the user.** macOS 27.3 did it at once for a scheme of our own, and for an app with ad hoc signing. (Tested with a test scheme, not with `claude`)
- **A link brings our normal windows forward.** `open` makes the receiving app active about 50 ms before the app gets the link. AppKit then raises the window that had the keyboard when the app was last active. Putting the window back afterwards isn't enough: it was visible for 50 to 90 ms, which looks like a flash. A second flash came when the chooser closed, because the next window got the keyboard and was raised. So our windows give the keyboard to an invisible window when our app stops being active, and take it back when the user clicks or opens them. With that, 20 links in a row raised nothing. (Tested)
- **macOS can refuse to activate our app at its start,** and then its windows open behind the others. Without a Dock icon, the user can't find such a window. `orderFrontRegardless()` still leaves it behind the active app, so let it float until our app is active. (Tested with `open -g`)
- **A link can start our app.** If our app is closed or has crashed while it is the default, macOS opens it to deliver the link. Handle a link that arrives during launch.

### Being the default app changes account sign-in

Claude checks whether it is the default app for `claude://`. When it isn't, it signs in through a macOS sheet attached to its own window, so the sign-in returns to the right account by itself. (Tested: the log says `Not the claude:// handler; keeping ASWebAuth`)

Sign-in links can still arrive. Claude switches to the browser if the sheet fails or gives no answer for 60 seconds. Some of these choices also depend on settings that Anthropic can change remotely. (Code)

If such a link goes to the wrong account:

- **Google sign-in:** Claude ignores a code that doesn't answer a sign-in it started. The sign-in fails, but nothing else changes. (Code)
- **Email sign-in link:** we saw no such check in the part we read. Assume that it could sign the wrong account in.

### Connector sign-in

With a Claude Code session open, we connected a connector of the claude.ai account twice. Each time, a link to that session arrived, and Claude added the connector to the session about a second later. (Tested) The first time, a second link to the session followed 17 seconds later. We don't know why. No link of another kind arrived. We didn't see what else the link contained, because we log only its kind.

Without a session, we connected it in Claude's settings, over a new chat. It came back as a "new chat" link, and the connector was connected in the account that got it. (Tested) So a connector sign-in seems to return to the page behind the settings.

The tool servers of Claude Code plugins sign in differently. They return to an address on `localhost`, so no `claude://` link arrives and nothing needs routing. (Tested)

This fits what others report:

- The connector's service returns to [`https://claude.ai/api/mcp/auth_callback`](https://claude.com/docs/connectors/building/authentication) in the browser, and not to the app. (Reported)
- When Claude opens the browser, it passes the `claude://` link to return to. In February 2026, that was [`claude://claude.ai/settings/connectors`](https://github.com/anthropics/claude-ai-mcp/issues/38). (Reported) We didn't see this link. Our table doesn't list this link, so it counts as unknown and asks.
- The browser must be signed in to the same Claude account as the app. Otherwise Claude shows an "Account mismatch" page with a button to switch accounts, [since February 2026](https://github.com/anthropics/claude-ai-mcp/issues/38). A user still reported in March 2026 that Claude [connected the browser's account without a warning](https://github.com/anthropics/claude-code/issues/40915). (Reported) Our app can't see or change the browser's account.

Claude can also finish a connector sign-in in the app, unless an administrator turns this off with [`disableConnectorSignInInApp`](https://support.claude.com/en/articles/12622667-enterprise-configuration). (Reported) The code for that setting looks for `step=finish` in links to `claude://claude.ai/mcp-auth-callback/…`. (Code) We haven't seen such a link arrive. It can carry the sign-in itself, so we always ask.

- For callbacks under `/mcp-auth-callback/sdk`, Claude compares the link's `state` value with the sign-in it is waiting for. With no match, it doesn't use the link for that sign-in. A link sent to the wrong account should therefore fail to connect.
- Claude passes other connector callbacks to its web page. We don't know what happens there when the account is wrong.
- Claude's code also handles `https://` links passed on by macOS. This version doesn't declare the web domains that would need, so it shouldn't receive any. If that changes, those links would bypass our app.

### Kinds of link

The host and first part of the path say what a link is for. (Code)

| Link starts with | Purpose | Suggested wording |
| --- | --- | --- |
| `claude://claude.ai/mcp-auth-callback` | Connector sign-in | Finish connecting a connector |
| `claude://login/google-auth`, `claude://claude.ai/magic-link`, `claude://claude.ai/sso-callback` | Account sign-in | Finish signing in |
| `claude://claude.ai/chat`, `claude://claude.ai/project` | Open a chat or project | Open a chat, Open a project |
| `claude://claude.ai/new` | New chat. `?q=` fills in the message without sending it, and Claude warns about it. Claude adds the text below a draft that is already there (Tested) | Start a new chat |
| `claude://claude.ai/epitaxy`, `claude://claude.ai/code`, `claude://code`, `claude://resume` | Claude Code session | Open a Claude Code session |
| `claude://cowork` | Cowork task or shared artifact | Open in Cowork |
| Anything else | Unknown | Open a Claude link |

[High Raven](https://github.com/rrgmc/highraven/blob/master/docs/claude-code.md) tried the session links (Tested there):

- `claude://claude.ai/epitaxy/local_…` brings a session of the desktop app to the front.
- `claude://claude.ai/code/session_…` opens a terminal session by its Remote Control ID, without taking it over.
- `claude://resume?session=…` takes a terminal session over, even while the terminal has it open.

Claude Code writes `sessions/<pid>.json` in its code folder for each running session. High Raven's notes name the fields `hostSessionId`, for `epitaxy` links, and `bridgeSessionId`, for `code` links. Its ID can start with `session_` or `cse_`. For `resume` links we expect `sessionId`, which the notes don't mention. (Reported) Finding the account of a running session this way worked with real files. (Tested, but we don't know with which kind of session link)

Juggler also routes `codex://` links for the ChatGPT app. Keep the scheme and the link kinds in a table, so that another app can be added later.

### Links with a folder

- `claude://code/new?folder=<path>` starts a Claude Code session in the folder. It can have several `folder` entries. `ssh_host` and `ssh_folder` name a folder of another computer, and Claude refuses them together with `folder`. (Code)
- `claude://cowork/new` also takes `folder`, for Cowork, which has no command for the terminal. (Code)

## Running the command-line programs

- `claude` and `codex` read the same code folder as the desktop apps, from `CLAUDE_CONFIG_DIR` and `CODEX_HOME`. Each folder of Claude Code has [its own sign-in](https://code.claude.com/docs/en/authentication), in the Keychain. We don't know whether the desktop app shares it. (Reported)
- `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN` and `CLAUDE_CODE_OAUTH_TOKEN` come before the sign-in of the folder. (Reported)
- An alias or a variable in the shell's settings can choose another account. Set the variables after those settings have loaded, and start the program from `sh`, which doesn't know the alias. (Tested)
- An app opened from the Dock doesn't know the user's `PATH`. Start the user's shell with `-l -i` to get it. `csh` and `tcsh` accept `-l` only alone. (Tested)
- Terminal, iTerm and Ghostty run a `.command` file that `NSWorkspace` opens with them, without a permission to control them. (Tested) Ghostty first asks whether it may execute the file, each time. (Tested) Its author says that this [can't be turned off](https://github.com/ghostty-org/ghostty/discussions/10203). Tabby doesn't declare that it opens such files.
- Ghostty 1.3.0 and later has [scripting](https://ghostty.org/docs/features/applescript). `new window` takes a command and a folder, and Ghostty doesn't ask about the command. (Tested) macOS asks once for permission. (Reported)

## Designing the link chooser

Juggler already asks which account a link belongs to. (Reported) These points are where this project can do better.

### Preselect the account that started it

MultiClaude preselects the account in front, or the one used last. That is wrong in the case that matters most:

1. The user starts connecting Gmail in account A. The browser opens.
2. The user looks at account B while waiting.
3. The user finishes in the browser. The link arrives, and B is preselected.

**Idea:** record which Claude was in front each time a browser comes forward. When a sign-in link arrives, preselect that account and say why: "Work was open when your browser came forward". This is only a guess, so still ask.

The default browser may be a picker app that opens another browser. Recognize browsers by whether they can open `https` links, not only by the default setting. Some terminals, media players and automation tools can open them too, so this finds more than browsers. (Tested)

**Idea:** for a Claude Code session link, look for the session in each account's Claude Code folder. If exactly one account has it, preselect that account.

### What to show

- What the link is for, in the wording from the table above.
- Each account's name, color and icon, and whether it is open.
- The preselected account and the reason for it.
- Closed accounts too, in a second group. MultiClaude lists only the open ones when any is open, so a link for a closed account can't be delivered.

Return accepts, Escape cancels, and the arrow keys or number keys choose. Custom radio buttons in AppKit didn't respond to arrow keys until we added that. (Tested)

### When not to ask

- Only one account exists: use it.
- One account is open and others are closed: MultiClaude delivers without asking. For sign-in links, asking is safer.
- **Idea:** let the user save a rule per kind of link, such as "Always open chats in Work". Don't offer this for sign-in links, because the right account changes each time.

### After the choice

- **Cancel drops the link.** Never fall back to another account.
- **Closed account:** open it, wait until it is ready, then deliver. MultiClaude's fork checks every half second for up to 30 seconds, then waits 3 more. A link that arrives too early is partly lost:
  - Half a second after macOS reported the start, a "new chat" link with text opened Claude without the text. Claude's log said `navigateTo loadURL rejected`. A second link, sent 2.6 seconds later, kept its text. With a wait of 3 seconds, a first link kept its text both times, and the log had no such line. (Tested)
  - From its code, we expected Claude to keep such a link until its page is ready. (Code) So a link that seems to arrive isn't proof. Test with a link whose text you can see.
  - macOS reported the start after 0.4 to 0.7 seconds, Claude's window existed after 0.5 to 1.1 seconds, and Claude accepted typing after 2.3 seconds. (Tested)
- **Failed delivery:** say so and name the account. Don't try another one.
- **Confirm success** briefly, such as "Sent to Work", and bring that window forward. macOS reports only that the link was sent, not that Claude accepted it.

### Several links at once

- Show one chooser at a time and keep the other links waiting.
- Ignore an exact copy of a link that is already waiting.
- A modal dialog still lets new links in, so protect against opening a second chooser. (Tested)
- A modal dialog started from a block on the main dispatch queue holds up every other block on that queue until it closes. Use timers in the `.common` run loop mode, or avoid modal dialogs. (Tested)

## Delivering a link to one account

Opening the link normally would send it back to our own app. Send the "open URL" Apple Event (`kInternetEventClass`, `kAEGetURL`) to the chosen process ID instead. (Code; we tested delivery only with a demo app)

- macOS asks for permission before one app may send this event to another. `AEDeterminePermissionToAutomateTarget` says so without asking. (Tested with a stand-in app, not with Claude) Explain this before the first delivery, and explain how to fix a refusal.
- To bring the window forward, call `unhide()`, then `NSApp.yieldActivation(to:)`, then `activate(from:options:)`. This also switched to the right Space in the installed app, 4 times out of 4. (Tested)

## Protecting links

- Never log, show or save a full link. Email sign-in links carry their code after `#`. (Code)
- For a recognized link, log only its kind, such as "chat". For any other link, log only the scheme and the host. MultiClaude also logs the first part of the path, but in an unknown link that part could be an ID.
- Keep waiting links in memory only, and drop them when they are used, cancelled or the app quits.
- Leave links out of crash reports, notifications and the clipboard.
- Test with invented links that contain a recognizable fake code, then search the log for that code.

## Other apps

### ChatGPT

We read version 26.1218.42203, and once started it twice with empty folders on 24 December 2026. Every point here is from its code, unless it says otherwise. (Code)

- It grew out of the Codex app and keeps its names. Its bundle ID is `com.openai.codex`, and its links start with `codex://`. Its default folders are `~/Library/Application Support/Codex` and `~/.codex`.
- `CODEX_ELECTRON_USER_DATA_PATH` sets the app folder, and `CODEX_HOME` the code folder. ChatGPT opens a second profile with both variables and with `--user-data-dir` for the same folder, because its browser engine reads the argument. Pass all three. Two processes then ran at the same time, each with its own folders, and no file of the default folders was open or changed. (Tested, not signed in)
- **The sign-in is in the code folder,** in `auth.json`. Two accounts with the same `CODEX_HOME` would share it.
- To find the running accounts, read the process's environment. (Tested)
- With the app folder set, only one process can use a folder, and `CODEX_HOME` is kept. Without it, a `CODEX_HOME` from the user's shell settings wins.
- Chats are files such as `sessions/2026/12/24/rollout-<time>-<ID>.jsonl` in the code folder, or in `archived_sessions`. They can be compressed, with `.zst` at the end. We haven't seen a real one.
- It makes itself the default app for its links when it starts.
- All accounts write their logs to the same folder, `~/Library/Logs/com.openai.codex`. (Tested) We don't know whether links appear there.
- It also opens `https://chatgpt.com` links. macOS gives those to ChatGPT directly, so they never reach our app.
- It updates itself with Sparkle, in place. That probably removes the icon of a copy, and starts the copy again without its folders. (Idea)
- Its settings can choose another Dock icon, which then hides ours while the app runs. The choice is shared by all copies.
- It moves itself to Applications only when it runs from a disk image, so our copies stay where they are.

#### ChatGPT links

| Link | Purpose |
| --- | --- |
| `codex://connector/oauth_callback` | Finishes a connector sign-in |
| `codex://new`, `codex://threads/new` | New chat. `path` is the folder to work in, and `prompt` fills in the message. [Documented](https://developers.openai.com/codex/app/commands) |
| `codex://threads/<ID>`, `codex://threads/wake/<ID>` | An existing chat. With `view=review`, `path` is a file and not a folder |
| `codex://chatgpt/share/<ID>`, `codex://shared-thread` | A shared chat |
| `codex://plugins/install`, `codex://pets/install`, `codex://codex-app/apply-config` | Installs or changes something |
| `codex://settings/connections/remoteControl/add` | Pairs a device |
| `codex://teams/<ID>/join` | Joins a team |

There are more, such as `settings`, `skills`, `automations` and `cloud`. Signing in to an account doesn't use a link: the browser answers a server on the Mac.

### Antigravity

We looked at Google's Antigravity app, version 2.42.0, and left it out. We didn't run two accounts.

- It is an Electron app, so `--user-data-dir` should separate its app folder. Its other data is in `~/.gemini`, and we found no documented way to move that.
- The Keychain holds one Antigravity sign-in, under the service `gemini` and the account `antigravity`. (Tested) [One report](https://github.com/pingdotgg/t3code/issues/50337) says that all copies share it, so the last sign-in wins. [Another project](https://github.com/openbot-hub/openbot/issues/33428) found its accounts separate. Neither is about running two desktop apps.
- The variable `AGY_CLI_FORCE_FILE_TOKEN_STORAGE` is said to keep the sign-in in a file instead. The app contains it. (Code) We found no test of it with the desktop app.
- [Google's terms](https://antigravity.google/terms/) forbid sharing or pooling plans across several users. They don't mention one person with several accounts. [An article](https://flaviocopes.com/google-ai-account-bans/) reports a Google support reply that several accounts running at once on one computer look like pooling. We couldn't open that reply.
- Its links start with `antigravity://`. These are the ones that version 2.42.0 handles (Code):
  - `antigravity://open?prompt=<text>` starts a new conversation with the text filled in. [Google documents it](https://antigravity.google/docs/features/). `project=<ID>` chooses the project, and isn't documented.
  - `customizations/marketplaces/…`, `plugin/<ID>` and `plugins/<ID>` open a plugin or skill.
  - `teleport/ai_studio` imports from AI Studio, and `oauth-success` reports a finished sign-in.
- No link opens an existing conversation. The app has a page for each one, `/c/<ID>`, but no link reaches it. (Code)

## Interface lessons

- **Every click needs a visible result.** In MultiClaude, clicking an open account left the menu open. If that account was already in front, the click seemed to do nothing. Close the menu after every click. The fork does this now, but we didn't retest it with a real click.
- **Show which account is active**, even while the pointer is over its row. MultiClaude replaces that label with a quit button.
- **Keep quit away from the main click.** A quit button that appears under the pointer is easy to press by mistake.
- **Explain dependent settings.** If one setting needs another, dim it and say what it needs.
- **Give the link chooser its own window, and close it after the choice.** Juggler shows links in its main window and leaves that open.
- **Leave out unrelated features.** MultiClaude also manages keep-awake, scrolling and usage. This project doesn't need them.

### Settings window

- **Give a page a constant height if its content changes a lot.** When the Accounts page grew after a click, `NSTabViewController` resized the window only at the next change. SwiftUI then centered the page in the lower window, and its top went under the toolbar. The Links and General pages did follow their height. We didn't find the reason for the difference. (Tested on macOS 27.3)
- **With keyboard navigation on in macOS, plain SwiftUI buttons get a focus ring,** and a click doesn't move the focus to the clicked button. Show the focus in the row's background, and move it with the selection. (Tested)

### App icon

- From one Icon Composer document, Xcode 27 makes the layered icon for macOS 26 and later, and `AppIcon.icns` for macOS 14 and 15. (Tested: both are in the built app)
- **The `.icns` fills the inside of stroked lines,** although Icon Composer's own preview is right. Draw the layers as filled outlines. (Tested)
- In dark mode, a white layer without a fill of its own takes the background color. Set the fill for each appearance in `icon.json`. (Tested with `ictool`)
- The menu bar icon, `App/Assets.xcassets/MenuBarIcon.imageset`, repeats the symbols as an SVG of 18 points. macOS colors it as a template image. Strokes are safe there, unlike in the layers of the app icon. (Tested)
- At that size, linked rings with openings of half a point between their lines nearly filled in. Openings of 1.3 points stay clear. Move the centers closer together and draw a thinner line. (Tested in the demo's pictures)

## Code structure and tests

- Put the routing decision in a function without side effects. Its input is the kind of link, the accounts, which are open and which one started it. Its output is send, open then send, ask, or drop. We tested every case this way without starting Claude.
- Keep the waiting list separate from the window that asks.
- Add a demo mode with invented accounts, for screenshots and interface tests.
- Test with windows on different Spaces. A test on one Space misses problems.
- `SecStaticCodeCheckValidity` waits for work on other threads. Called from Swift tasks, a few checks at once can take every thread that Swift has for tasks, and none of them finishes. It happened on GitHub's Mac with 3 processors. Call it from a dispatch queue of your own. (Tested)
- An address on `http://localhost` needs no exception from macOS's rule for secure connections. (Tested)
- Use our own bundle ID, URL scheme and data folder, so the app can be installed beside Juggler.

**Decision:** build it in Swift with AppKit and SwiftUI. Most of the hard parts are macOS features: Apple Events, app activation, default apps and custom icons. Juggler shows that Tauri (Rust with a web interface) also works.

## Terms and names

Read on 24 December 2026. This is a summary by the project, not legal advice. The terms can change, so read them again before relying on this.

### Several accounts

| | Anthropic | OpenAI |
| --- | --- | --- |
| Several accounts for one person | The [Consumer Terms](https://www.anthropic.com/legal/consumer-terms) don't mention it. One phone number can verify [at most three accounts](https://support.claude.com/en/articles/8287232-verify-your-phone-number) | Allowed. The Help Center says that you can have [more than two](https://help.openai.com/articles/20001068) |
| Limit for one device | None found | [Paid personal plans have one](https://help.openai.com/en/articles/20001559-understanding-card-and-device-limits-in-chatgpt), without a published number. Free, Business, Enterprise and Edu plans don't count |
| Avoiding limits or bans | The [Usage Policy](https://www.anthropic.com/legal/aup) forbids several accounts for avoiding detection or product guardrails, and another account for avoiding a ban. It doesn't name usage limits | The [Terms of Use](https://openai.com/policies/row-terms-of-use/) forbid circumventing rate limits or restrictions |
| Sharing an account | Forbidden | Forbidden |

- We don't know whether ChatGPT counts each data folder as a device of its own.
- We found no rule about a local copy of the Claude app. OpenAI's terms forbid copying or modifying its "Services", which include its software. They don't say whether this covers a second copy on the same Mac.

### Names and logos

- Anthropic's Consumer Terms ask for written permission to use its name or logos with other products. Its [Trademark Guidelines](https://www.anthropic.com/legal/trademark-guidelines) forbid changing the logos. Neither page has an exception for naming Claude in a plain description.
- OpenAI's [brand guidelines](https://openai.com/brand/) forbid changing its logos and designing a similar one. An app that works with OpenAI needs its own name, logo and design.
- Both forbid suggesting that they sponsor or endorse an app.

## Test first

These answers affect the design, so get them before building much. [Design](design.md#stages) says in which stage we test the first five. The last one isn't planned, because the design uses `--user-data-dir`.

1. **Do connector sign-ins arrive as `claude://` links while another app receives them?** Yes, as a link to the page where the sign-in started. (Tested with a Claude Code session and a new chat)
2. **What happens when a connector link goes to the wrong account?** Does it fail with a message, fail silently, or connect to the wrong account?
3. **Does an Apple Event delivered to a real Claude finish the sign-in?** Note any permission request from macOS.
4. **How long after opening is an account ready for a link?** Half a second after macOS reports the start is too early, and 3 seconds later was enough. (Tested) We know no better sign than a fixed wait.
5. **Does "the account in front when the browser opened" pick the right account?** Record it during normal use for a few days.
6. **Does `CLAUDE_USER_DATA_DIR` work in place of `--user-data-dir`?** It would give each account its own log.

## Sources

- [Juggler](https://madewithlove.com/about/playground/juggler/), by madewithlove. The app states an MIT licence. On the date above, the GitHub repository it links to wasn't public.
- [MultiClaude](https://github.com/QuentinCar0n/multiclaude), by Soma Labs, Apache 2.0. We use its ideas and copy no code from it.
- Our MultiClaude fork, branch `link-chooser`, which isn't published. It holds the tested decision function, waiting list and chooser. We copy no code from it either.
- Claude's own code and logs, read on the date above.
