<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/logo-dark.gif">
  <img src="docs/images/logo-light.gif" width="128" alt="Juggle's icon: a three-loop knot in violet and orange, with three balls juggled round it">
</picture>

# Juggle

**Every Claude, ChatGPT and Codex session you have open, in one widget on your Mac.**

Claude Code in any terminal or editor, the Claude desktop app and claude.ai; the ChatGPT app and Codex:<br>
see which one needs you, which is working and which is done, and go to it in one click.<br>
Keep it as a slim strip at the edge of your screen, or as a round button you put anywhere.

[![macOS 13 or later](https://img.shields.io/badge/macOS-13%2B-1f1a33?logo=apple&logoColor=white)](#install)
[![MIT license](https://img.shields.io/github/license/juggle-team/juggle?color=7c5cff)](LICENSE)
[![Last commit](https://img.shields.io/github/last-commit/juggle-team/juggle?color=d97757)](https://github.com/juggle-team/juggle/commits/main)

[Install](#install) · [What it follows](#what-it-follows) · [Privacy](#privacy) · [Guide](docs/GUIDE.md)

</div>

<br>

<img src="docs/images/hero.jpg" alt="Juggle open at the right edge of a Mac desktop: a list grouped by where each session runs (CLI, Desktop app, Web, Codex) and by account, with a session that needs you at the top, three working, one that hit an error and two that are done">

<sub>Grouped by account (one choice in the menu). Drawn from Juggle's own views with example sessions: `bash scripts/readme-shots.sh`.</sub>

## Why Juggle

You start Claude Code in a terminal, hand Codex another task, leave a claude.ai tab thinking and a ChatGPT chat answering, and an hour later you are clicking through windows looking for the one that has been waiting on you. Juggle keeps all of them in one place:

- **One list for Claude, ChatGPT and Codex.** Claude Code in terminals and editors (iTerm, Terminal, Warp, Ghostty, Cursor, VS Code), every copy of the Claude desktop app, claude.ai in Chrome, the ChatGPT desktop app, and Codex, from the app or the `codex` command. Each session says where it lives and under which account, so work and personal sit side by side without mixing.
- **It tells you when one needs you, and what it is asking.** A violet question mark the moment Claude or Codex asks for approval or a choice, with the ask itself on the row (`Allow Bash: npm test?`), and a short notice beside the strip if the list is closed. A working Claude Code or Codex session says what it is doing (`Editing RateLimiter.swift`, `Running cargo test`). ChatGPT chats show when they are working and when they are done.
- **Only what is open.** A Claude Code session is listed while it runs, a claude.ai chat while a tab shows it, and the Claude or ChatGPT app's chats of the last 24 hours while that app runs and still has them. Close, archive or delete it and it goes. Under **Show Sessions** the list can reach back 3 or 7 days instead, or take in only sessions in use: then opening one adds nothing, and a session joins once it works or needs you.
- **One click goes back.** To its tab in iTerm or Terminal, its editor, its Claude app window (in the copy signed in to the right account), its claude.ai tab, or the chat or Codex session in the ChatGPT app. A terminal session you closed is continued with `claude --resume`.
- **Two ways to keep it, both out of the way.** A strip one icon wide at either edge of the screen, where hovering slides the list out with every icon kept in its row. Or a round widget you drag anywhere, juggling one ball for each session at work, with a count of what changed since you looked; hover it and the list opens beside it.
- **No server of ours.** No account, no analytics: the app makes no connections of its own and listens only on `127.0.0.1`. The one thing it sends goes to Claude, through your own `claude` command, to keep session names current. [What it reads](#privacy).

Juggle never types into your sessions or answers for you: it watches, and takes you there. It is free, MIT-licensed and for macOS only.

## Install

Needs macOS 13 or later, the Xcode command line tools (`xcode-select --install`) and Claude Code.

**With Claude Code:** paste this into a Claude Code session, and it installs everything and tells you what to click:

> Install https://github.com/juggle-team/juggle by following its AGENTS.md

**By hand:**

```bash
git clone https://github.com/juggle-team/juggle ~/juggle
cd ~/juggle
bash install.sh                 # builds the app, adds the Claude Code (and Codex) hooks, starts the widget
bash scripts/setup-chrome.sh    # optional: claude.ai in Chrome
bash install.sh --watch-desktop # optional: the Claude desktop app
```

The first build needs the network: Swift Package Manager downloads Sparkle, the update framework (a prebuilt binary from its GitHub releases). Juggle built this way never starts it.

For the Claude desktop app, System Settings opens on Privacy & Security › Accessibility: **turn on the switch next to Juggle**. Nothing from the desktop app shows up until you do. ChatGPT and Codex are listed with no setup; for Juggle to see when Codex waits for your approval, approve its hook once inside Codex: type `/hooks` (Codex asks for this for any hook added from outside it).

The first time Juggle starts with something left to set up, a **Set Up Juggle** window lists the three things it can follow (the Claude Code hooks, with Codex's when Codex is installed; the desktop app's switch; the Chrome extension), each with a button that does it or shows how; a row ticks itself once it is done. Open it again any time with **Set Up Juggle…** in the menu bar icon's menu.

## A look around

### Two ways to keep it

<img src="docs/images/modes.gif" alt="Two screens side by side. Left: a strip of session icons at the screen's right edge widens into the full list. Right: a round button in the corner, juggling balls for the sessions at work, a violet ball resting at the bottom of its violet ring for the session that needs you, and a count of 2 on its rim, and the list opening above it.">

- **Side strip:** sits at the edge of your screen. Hover it and the list slides out, each session in the row its icon was in.
- **Round widget:** a button you put anywhere. It juggles one ball per working session; a session that needs you drops its ball to the bottom of the button until you handle it, and the ring turns violet (it breathes twice when the first one lands, then stays still). With Reduce Motion on, the ball fades in instead of falling.

Pick one under **Show As** in the menu bar icon's menu.

### It tells you when something changes

<img src="docs/images/notice.jpg" alt="Beside the closed strip, a notice reads: Migrate billing to Stripe webhooks, and under it: Allow Bash: npm test?">

When a session finishes, hits an error or needs you while the list is closed, a short notice says so, with what it asks. Click it to go there. A question is announced once, and not again until the session does something new.

### Every session's state at a glance

<img src="docs/images/statuses.png" alt="The six status symbols: Needs you, Working, ChatGPT or Codex working, Done but not seen yet, Done, Hit an error">

**Needs you** means Claude or Codex is waiting for your approval or a choice. Where its hooks say so, the row's second line names it (`Allow Bash: npm test?`, `Allow command: cargo test?`, or the question itself), and a working session's says what it does (`Editing RateLimiter.swift`).

### And more

- **Control+Option+J** opens the list from anywhere with the keyboard on it: type to search, ↑ and ↓ to move, Return to go.
- **Control+Option+N** goes straight to the next session that needs you, the one waiting longest first.
- Juggle's icon in the menu bar shows how many sessions need you.
- Group sessions by account, and fold the groups you don't need.
- Pin a session to the top, or search: Return goes to the first match.
- Keep the list open instead of opening it on hover.
- Choose how far back the list reaches: the last 24 hours, 3 days or 7 days, or only the sessions in use (**Show Sessions**).

All of it is in the [guide](docs/GUIDE.md).

## What it follows

| Where it runs | How Juggle knows | Setup |
| --- | --- | --- |
| Claude Code in a terminal, Cursor or VS Code (working / needs you / done, and what it asks or does) | Claude Code hooks, and the session files Claude Code keeps on your Mac | Automatic |
| claude.ai in Chrome | A small Chrome extension | 3 clicks |
| Claude desktop app: Code and Cowork sessions | The app's own records on your Mac | Automatic |
| Claude desktop app: chats, live status of what's open (including cloud), and projects at work, each as one row that opens to show its threads | macOS Accessibility (beta) | 1 switch |
| ChatGPT desktop app: chats of the last 24 hours (or 3 or 7 days: **Show Sessions**) while it runs (working / done) | The app's own records on your Mac (`~/.codex` and its log) | Automatic |
| Codex, from the app or the `codex` command (working / needs you / done, and what it is running) | The session files Codex keeps on your Mac (`~/.codex/sessions`), and a Codex hook for its approvals | Automatic; the hook is approved once in Codex (`/hooks`) |

Several Claude Code config folders (`~/.claude`, `~/.claude-<name>`) and several copies of the desktop app are all found from what is running, whatever their folders are called. Sessions appear as soon as Juggle starts, with no message needed first; the [guide](docs/GUIDE.md#the-order-and-the-labels) says how the list is ordered and labelled.

## Privacy

Juggle makes no network connections of its own, only listens on `127.0.0.1`, and keeps its list in `~/Library/Application Support/Juggle`. One thing leaves your Mac: to keep a Claude Code session's name current, Juggle runs your own `claude` command, which sends a few of that session's latest messages to Claude (below).

<details>
<summary><b>Exactly what Juggle reads</b></summary>

- Titles are the ones Claude gave the sessions; until a Claude Code session has one, the first line of your first message is shown. For a Claude Code session on this Mac (in a terminal, an editor or the desktop app), once Claude has first answered and then every fourth message, Juggle asks Claude Haiku whether the name still says what you are working on, and shows the new one if not. It runs `claude -p` with no tools, signed in as the session's config folder is, and gives it the current name, the start of your last six messages (300 characters each) and of Claude's last reply (600). This counts toward your Claude usage. It is skipped when that login has a different email from the session's, for a session you named with `/rename`, for one quiet for more than a day, and without Claude Code's `claude` program (the command, or the copy in the VS Code or Cursor extension or the desktop app). Sessions on the web keep the name claude.ai gives them. The messages are kept in memory only; the name is saved with Juggle's list, and changes only there, not in Claude.
- For Claude Code, Juggle reads the start and end of each recent transcript (`<config folder>/projects`) for the title, folder and account, and the start of your latest messages and Claude's last reply (for the session's name, above), the account's email from `.claude.json`, and the small file Claude Code keeps per running session (`<config folder>/sessions`) for whether it is working or idle, and since when. A row still shown as working whose Claude Code has been idle for 10 seconds with no word from its hooks says **Interrupted**, with an exclamation mark: the turn ended without an answer (stopped by the app, a crash or a lost connection). For the desktop app it reads the records of its Code and Cowork sessions, which also say which ones you archived.
- To find the folders Claude keeps its profiles in, whatever they are called, Juggle looks once a minute at the command line of running `claude` processes and copies of the Claude app (the `--user-data-dir` they were started with, and `CLAUDE_CONFIG_DIR`). It keeps the folders it found in `~/Library/Application Support/Juggle/profiles.json`, and nothing else from those processes.
- The Chrome extension reads the status of the chat open in each claude.ai tab, and asks claude.ai (as the page itself does) for your account's email and the titles and times of your recent chats. It tells Juggle which chats and Code sessions your claude.ai tabs show, the moment a tab opens, closes or moves on. For Claude Code sessions on the web (claude.ai/code) it asks claude.ai every half minute for their state (working, done, hit an error), the way the Code page fills its sidebar; claude.ai's "waiting for you" doesn't tell a real ask from a turn that ended with a question in its text, so only a tab or window that shows the session, and sees a button to press, marks it as needing you; a session is listed while a tab or a desktop app window shows it. These addresses aren't a documented API; if one stops working, only open tabs are listed.
- With desktop watching on, the app reads the Claude app's window (button names, titles, addresses, links) to tell its status, and which Claude Code projects its sidebar says are running or have unread messages. While a session in VS Code or Cursor is marked unseen, it also reads the title of that editor's front window, to tell when you have opened the session's tab.
- For ChatGPT and Codex, Juggle reads, without changing anything, the app's list of chats (`~/.codex/sqlite`) for their titles and times, the files of Codex sessions (`~/.codex/sessions`) for whether a turn is running and which tool call it is making, and the app's log (`~/Library/Logs/com.openai.codex`) for which chats are being answered. These are the app's internal files: if an update changes them, ChatGPT rows stop appearing.
- Install adds Juggle's hook to the `settings.json` of each Claude Code config folder: Claude Code runs it when a session starts and ends, for each prompt, before and after each tool call, when it asks for permission, for its notifications, and when it stops, fails or is interrupted (the newer of these events only on a Claude Code new enough to have them). The hook passes each event, as Claude Code wrote it, to Juggle on `127.0.0.1`, with the names of the terminal or editor it runs in. Juggle reads the session's id and folder, where its transcript is, the event, the first line of your prompt while the session has no title, a notification's message, and of a tool call only what the next point says. The hook never answers for Claude Code: it prints nothing.
- What a session asks or does (the row's second line) comes from the hooks: of a tool call Juggle reads only the tool's name and its main argument: the command (without quoted text, settings, passwords, tokens or key-like strings, and with a web address cut to its host), the file's name, the host, an agent's short description, or the question Claude asks you. Never a file's content, an edit, an agent's instructions, a search, a plan or what a tool returned. It is kept in memory only: never saved, searched or logged, and gone when Juggle quits.
- Install adds one hook to Codex's `~/.codex/hooks.json` (when Codex is installed): Codex runs it when it is about to ask for an approval, and it sends Juggle the session's id, the tool and its input, of which Juggle reads only what is said above. It never answers for you: it prints nothing. Codex runs it only once you have approved it in Codex (`/hooks`).

</details>

## Status

Juggle is new (first released in December 2026) and changing fast. Part of it reads other apps' internal files and windows (the Claude desktop app, claude.ai's pages, ChatGPT), so an update to one of those can break that part until Juggle catches up; the rest keeps working. Bugs and ideas: [issues](https://github.com/juggle-team/juggle/issues).

<details>
<summary><b>Known limits</b></summary>

- Desktop app: chats are listed only once they have been open in a window (Code and Cowork sessions are listed from disk). Live status is seen only for the session open in each window, and depends on the app's current interface. An archived Code session that runs on your Mac leaves at once. One in the cloud leaves when an app window shows it archived (at once, if it is open there) or, with the Chrome extension, within half a minute (while claude.ai lists fewer than 50 of them); otherwise it stays until you open it or it is older than the list reaches. A Code session deleted in the app leaves once a window of that copy shows the Code view with its sidebar open (that list is how Juggle sees what the app still has).
- claude.ai: the Claude in Chrome side panel isn't covered. A chat that isn't open in a tab is opened in Chrome's last used profile, which may be signed in to another account.
- Codex: a session shows Needs you only once its hook is approved in Codex (`/hooks`), and never while `~/.codex/hooks.json` has another approval (`PermissionRequest`) hook of your own, which may answer for you without Juggle knowing. A click on a Codex session started with the `codex` command opens it in the ChatGPT app, but its approval may be waiting in the terminal you started it in.
- A session counts as seen when you click it in Juggle, send it a new message, or have its claude.ai tab, its desktop app window or (with desktop watching on) its Claude tab in VS Code or Cursor in front. For sessions in a terminal, Juggle can't tell that you were already looking.

</details>

## Update and remove

```bash
cd ~/juggle && git pull && bash install.sh   # update
bash uninstall.sh                                     # remove
```

After an update, turn the Accessibility switch on again if you use desktop watching (each build is a new app to macOS). The Chrome extension reloads itself within a minute when its files change (from version 0.6; an older one must be reloaded once in `chrome://extensions`).

## Contributing

`bash scripts/check.sh` runs what CI runs: lint, type check, unit and end-to-end tests. If a change alters what Juggle looks like, `bash scripts/readme-shots.sh` redraws this page's pictures. How a release is built, signed and published: [docs/RELEASING.md](docs/RELEASING.md).

## Sponsors

Juggle is supported by:

<p>
  <a href="https://blocks.diy"><picture><source media="(prefers-color-scheme: dark)" srcset="Resources/sponsors/blocks-white.svg"><img src="Resources/sponsors/blocks.svg" alt="Blocks" height="44" align="middle"></picture></a>
  &nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;
  <a href="https://www.altahq.com"><picture><source media="(prefers-color-scheme: dark)" srcset="Resources/sponsors/alta-white.svg"><img src="Resources/sponsors/alta.svg" alt="Alta" height="32" align="middle"></picture></a>
</p>

## Contributors

<p align="center">
  <a href="https://github.com/doneumark"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/contributors/doneumark-dark.png"><img src="docs/images/contributors/doneumark-light.png" width="150" alt="Don Neumark (@doneumark)"></picture></a>
  <a href="https://github.com/francisziv"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/contributors/francisziv-dark.png"><img src="docs/images/contributors/francisziv-light.png" width="150" alt="Ziv Francis (@francisziv)"></picture></a>
  <a href="https://github.com/juggle-team/juggle/graphs/contributors"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/contributors/more-dark.png"><img src="docs/images/contributors/more-light.png" width="150" alt="Two more contributors"></picture></a>
</p>

## License

[MIT](LICENSE). Unofficial community project, not affiliated with Anthropic or OpenAI.
