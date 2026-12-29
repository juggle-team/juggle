# Cursor, Grok Bot and Muse on macOS

This fork adds native Cursor / Grok Build chats and opt-in monitoring of
Grok Bot and Muse **windows**. The steps below don't install Claude Code
or Codex hooks. The upstream installer and downloads don't include these changes.

## Try the branch

On macOS 13 or later with Xcode or its command line tools installed, quit
any running Juggle first. This build replaces `~/Applications/Juggle.app`
and shares preferences with the original app. Start with a fresh checkout:

```sh
gh repo clone nadavzv-hub/juggle ~/juggle -- --branch local/agent-integrations
cd ~/juggle
bash scripts/test-agents.sh
bash scripts/bundle.sh ~/Applications/Juggle.app
```

If you already have this fork checked out, use its `local/agent-integrations`
branch and skip the clone. If the build reports missing `SwiftUIMacros`,
set `JUGGLE_SDK` to an installed compatible SDK path (for example,
`/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk`) and rerun the build.

From the checkout, enable the integrations you want:

```sh
# Optional: install the Cursor observer.
/usr/bin/python3 -B scripts/cursor_setup.py
# Start Juggle. Omit "--args --enable-agent-windows" for Cursor alone.
open ~/Applications/Juggle.app --args --enable-agent-windows
```

Quit any running copy before rebuilding or launching with the setup flag.
macOS may require granting Accessibility again after a rebuild. For normal
launches, open `~/Applications/Juggle.app`. Hover over the strip, or press
Control-Option-J. Group by Account is on by default and remembers an explicit
opt-out. The Claude group is the desktop app. Rows use the installed app icon
with a status badge at the lower right. A dash means the status is unknown.

## Cursor / Grok Build

The setup script adds observers alongside existing `~/.cursor/hooks.json`
entries and saves the first copy as `~/.cursor/hooks.json.before-juggle`.
Keep this checkout in place while enabled. A prompt or tool event creates a
row. Cursor reports explicit questions, tool activity, turn completion or
failure, and session closure. Not all approval dialogs emit a question event.
Rows show the project folder name, if supplied, and a short chat ID. Clicking
uses the full ID to open that conversation in Cursor's Agents Window via
`cursor://anysphere.cursor-deeplink/agent?id=…`. This route is version dependent.
When Cursor is running at Juggle startup, Juggle restores previously observed
chats within Show Sessions' time range without waiting for a new tool call.
An active state older than two minutes is shown as unknown until the next
event. Closed, dismissed and expired rows aren't restored.

The hook receives Cursor's normal JSON locally. It only forwards the chat ID,
status and project basename to `127.0.0.1:47823`, not prompts, tool inputs or
outputs. The widget stores its list in `~/Library/Application Support/Juggle`.
The hook makes no decisions and does not require a running widget.

## Grok Bot and Muse

Enable **Watch Grok Bot & Muse (Beta)** in Juggle's menu and grant **Juggle**
access in System Settings → Privacy & Security → Accessibility. Use **+**
and Shift-Command-G to enter `~/Applications/Juggle.app` if needed. Only
grant permission to a build you trust. These adapters read window structure
and control labels, not message values or window titles. Clicking raises
the corresponding window. They never press a button or submit a message.

Each row represents a window, not an individual chat in its sidebar. Switching
chats in a window can change the inferred status. The watcher samples about
every 1.5 seconds. English controls such as Stop generating, Approve + Deny,
and Send message indicate activity, a question, or readiness. The first idle
scan is Ready, not a notification. When the composer or Send button returns
after observed work, Juggle marks it Done and shows one pop-up, including
when the list is expanded. If the widget is hidden or being dragged, Juggle
can request macOS notification permission for a fallback alert. The alert
only shows the app name and “Done”. Short tasks, localized labels, custom controls,
and hidden windows can be missed. “Status unavailable” means there isn't
enough information; it doesn't imply success or failure.

For a local check, quit Juggle and launch it with
`open ~/Applications/Juggle.app --args --agent-diagnostics`. With Accessibility enabled,
`~/Library/Application Support/Juggle/agent-diagnostics.json` records only
which kinds of controls were detected per window, never their text. Normal
launches do not update the file.

## Turn off

Uncheck **Watch Grok Bot & Muse (Beta)**, revoke the Accessibility switch
if no other Juggle feature needs it, and quit Juggle. Remove only this
checkout's Cursor hooks before deleting or moving it:

```sh
/usr/bin/python3 -B ~/juggle/scripts/cursor_setup.py --remove
```

No login item is installed. The upstream `uninstall.sh` does not remove these
Cursor hooks and is unnecessary for this setup.
