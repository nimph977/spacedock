# Spacedock

Spacedock groups your running and pinned apps by Hyprland workspace in
[Omarchy](https://omarchy.org). The current workspace stays open while
the others fold into stacks. Drag a number to move a whole workspace,
or drag an app to give it a new home.

![Spacedock: the shelf, workspace 2 open, the others folded, folders](docs/screenshots/dock.png)

Rest the pointer on a folded workspace and it opens:

![Workspace 4 opened on hover, with an app name above the icon](docs/screenshots/hover-open.png)

Why it exists, and the model behind it: [docs/concept.md](docs/concept.md).
What may come next: [docs/ideas.md](docs/ideas.md). Changes:
[CHANGELOG.md](CHANGELOG.md).

## Features

- **Sections.** Each workspace with pinned apps or windows (and the one in
  front) gets a section: its label, the apps pinned to it, then the apps
  running there unpinned. A dot per window; the focused one is a bar.
- **Pinned to a workspace.** Clicking an app in a section brings its window
  forward (again: the next one), or goes to that workspace and starts it there.
- **Workspace as a set.** Clicking the label of a workspace where nothing runs
  goes there and starts all of its pinned apps.
- **Reorder workspaces.** Drag a number and the other sections slide
  aside. Drop **4** before **1** to make it the new **1**. Workspaces
  **1–3** shift to **2–4** with their windows, pins and saved Omarchy
  layouts. The bar and `Super` + number follow the new order. Release
  outside the workspace row to cancel.
- **Shelf.** Apps that open on whatever workspace is in front. It folds into
  a stack like the other sections and opens on hover (or stays open).
- **Drag** an app onto a section to pin it there: its windows from the section
  it came from move along. Onto the shelf to pin it there; off the dock to
  unpin it. Right-click for the same, and to close an app's windows.
- **Collapse.** Sections other than the one in front fold into a small stack
  and open out when you rest the pointer on them or go to the workspace.
- The **apps button** opens the Omarchy menu or Omarchy's app launcher, or
  is hidden. Drag an app out of the launcher onto the dock to pin it there:
  a folded section or shelf opens while you hold it over it, and the icons
  part to make room where it will land.
- **Folders** show their contents as macOS's dock does: a fan of the newest
  files, a grid or a list; right-click to sort them (date added, modified,
  created, name, kind) and to show the folder as its icon or as a stack of
  its newest files. Click a subfolder to step into it; the path on top,
  Backspace, Alt+Left or the mouse's back button lead back. Drag a file out
  onto an app's window, a folder or an app on the dock.
- **Drives.** USB sticks, drives and SD cards sit at the dock's end while
  Omarchy has them mounted, drawn as a USB stick in the theme's accent, and
  work as folders do: their contents, drops, sort and view (shared by all
  drives). Right-click to open one in Files or eject it: it is unmounted,
  locked if encrypted and powered off, and a notification says when it can
  be pulled out.
- **Quick Look.** Space over a file in a folder shows it; Space or Escape
  closes it.
- **Drop files** on an app that opens their types to open them with it, or
  on a folder to copy them in.
- **Tailnet.** While Tailscale runs, its online machines sit at the dock's
  end (folded into the Tailscale mark when there are more than three, or as
  set). Drop files or folders on one to send them with Taildrop (a folder
  goes as a .zip); click it to open it in Omarchy's Files over sftp, send
  files or copy its name, DNS name or addresses. Each machine is a screen
  in the theme's accent with its OS on it, drawn as the folders are.
- **Appearance**: background, opacity, blur, border, corners, icon size,
  hover effect (grow, lift, glow), an icon set for the dock alone or the
  Theme's (Omarchy's menu, Look > Icons), and apps asking for attention
  bounce or pulse.
- **Auto-hide**: always, or smart (only while a window reaches under the
  dock); the bottom edge brings it back. Smart auto-hide is also a switch in
  the apps button's right-click menu.
- **Previews.** Rest the pointer on another workspace to see it live; click
  a window to jump to it.
- **Agent badges.** A terminal running a coding agent shows whether it works,
  waits for you, or is done, with the agent's icon in its corner; T3 Code
  shows its threads the same way (see [Agent badges](#agent-badges)).
- **Settings** (right-click the apps button or the dock's empty space, or
  `omarchy-shell spacedock settings`): pages for appearance, icons,
  behavior, workspaces, the shelf, folders, the tailnet and About.
- **Your language**: follows Omarchy's display language (English, Polish).

![The settings panel in Polish](docs/screenshots/settings-pl.png)

![A folder as a fan of its newest files](docs/screenshots/folder-fan.png)

![A folder as a grid](docs/screenshots/folder-grid.png)

![Quick Look over a folder's grid](docs/screenshots/quick-look.png)

![A live preview of workspace 5 above its section](docs/screenshots/preview.png)

![Agent badges: waiting on workspace 2, working in Thunderbird](docs/screenshots/agent-badges.png)

## Config

Workspace reordering works out of the box with Hyprland's
`hl.dsp.workspace.change_id`. It only uses visible numbers in the same
monitor's block of ten. Hidden numbers keep their assignments. Spacedock
cancels a move if it would affect a workspace borrowed from a disconnected
monitor or overwrite an unrecognised Omarchy layout file.

If windows shift by one workspace after the monitor wakes, see
[Workspaces after monitor sleep](#workspaces-after-monitor-sleep).

`~/.config/omarchy/spacedock.json`, reloaded on save; the settings panel
writes the same file:

```json
{
  "shelf": true,
  "collapse": true,
  "pins": { "shelf": ["zen"], "3": ["org.mozilla.Thunderbird", "mattermost-desktop"] },
  "layoutIcons": true,
  "folders": [{ "path": "~/Downloads", "name": "Downloads", "icon": "folder-download",
                "sort": "added", "view": "auto", "display": "stack" }],
  "autohide": "smart",
  "background": "theme", "opacity": 85, "blur": true, "corners": "theme",
  "iconSize": 36, "hover": "lift", "attention": "bounce", "menuButton": "grid",
  "motion": "theme"
}
```

Pins are desktop ids. `shelf: false` hides the shelf (its pins are kept),
`collapse: false` shows every section open; `defaultSpaces: false` drops
empty workspaces 1–5. `layoutIcons: true` marks each workspace's layout
under its number, as Omarchy's bar does: a square tiles, a circle scrolls, a
triangle floats. A folder's `icon` is `folder`,
`folder-download`, `folder-documents`, `folder-pictures`, `folder-music` or
`folder-videos`, drawn in the theme's accent; its `sort` is `added`,
`modified`, `created`, `name` or `kind`, its `view` `auto`, `fan`, `grid` or
`list`, its `display` `folder` or `stack`. `drives: false` hides plugged-in
drives; `driveFolder` holds their `sort`, `view` and `display`. `tailnet: false` hides the
tailnet's machines; `tailnetFold` is `auto` (fold above three), `open` or
`folded`.
Everything else has a row in the settings.

## Install

```sh
omarchy plugin enable priard.spacedock
```

### Workspaces after monitor sleep

On Omarchy 4.6.1, windows on workspace 1 can return on 2 while the
pin stays on 1, even if you never dragged a workspace. This can happen
when the last monitor disconnects during sleep. Omarchy assigns new
workspace numbers to Hyprland's temporary `FALLBACK` output and can
lose the original numbering when the display returns.

The **optional** [Hyprland helper](scripts/workspace-fallback.lua)
prevents [this shift](https://github.com/omacom/omarchy/issues/22530)
on future disconnects. Move any affected windows back manually.
Installing the dock leaves your Hyprland config unchanged. If you
already applied the workaround inline, skip these steps.

First, copy the helper into your Hyprland config directory.

```sh
cp -i ~/.config/omarchy/plugins/priard.spacedock/scripts/workspace-fallback.lua ~/.config/hypr/spacedock-fallback.lua
```

Then add this line at the end of `~/.config/hypr/hyprland.lua`, after Omarchy's defaults.

```lua
require("default.hypr.require_optional").module("hypr.spacedock-fallback")
```

Run `hyprctl reload` and check that `hyprctl configerrors` prints no errors.
The helper lets Omarchy handle disconnects when it already excludes
`FALLBACK`. To remove the workaround, delete the line and the copied
file, then reload Hyprland.

## Tests

The test suite uses Node.js and Lua 5.3 or later. It tests workspace
reordering and monitor disconnects with a simulated compositor and
temporary layout files.

```sh
node --test tests/
```

## Agent badges

Nothing to set up for the agents Omarchy installs from its menu (Claude Code,
Codex, Grok, OpenCode, Pi, Copilot, Antigravity, Cursor, Qwen, Kimi and the
rest):

- **The agent's icon** sits in the corner of any terminal it runs in, found
  among the terminal's processes, drawn by the icon set in use.
- **Its state** comes from [herdr](https://herdr.dev), which Omarchy hooks
  into every agent it installs: a terminal showing a herdr session takes the
  state of its most urgent agent (waiting on you, then done and not yet seen,
  then working). Right-click it for its agents; one opens in its pane.
- **T3 Code** gets a badge for its threads: a "!" when one asks a question
  or an approval, or failed; a spinning arc while they work, with their
  count past one; a check when one finished and you have not opened it in
  T3 Code yet. Right-click it for the latest threads and their states. The
  threads are read from T3 Code's database, read-only, whenever it changes.

"Agent status" and "Agent icons" on the Icons settings page turn either off.

An agent run outside herdr shows its icon, and its state only when it
reports it. For Claude Code, add the reporter to its hooks in `~/.claude/settings.json` (merge
with the hooks you have):

```json
{
  "hooks": {
    "UserPromptSubmit": [{ "hooks": [{ "type": "command", "command": "~/.config/omarchy/plugins/priard.spacedock/hooks/agent-hook working", "async": true }] }],
    "PostToolUse": [{ "hooks": [{ "type": "command", "command": "~/.config/omarchy/plugins/priard.spacedock/hooks/agent-hook working", "async": true }] }],
    "PermissionRequest": [{ "hooks": [{ "type": "command", "command": "~/.config/omarchy/plugins/priard.spacedock/hooks/agent-hook waiting", "async": true }] }],
    "Notification": [{ "hooks": [{ "type": "command", "command": "~/.config/omarchy/plugins/priard.spacedock/hooks/agent-hook waiting", "async": true }] }],
    "Stop": [{ "hooks": [{ "type": "command", "command": "~/.config/omarchy/plugins/priard.spacedock/hooks/agent-hook done", "async": true }] }],
    "SessionEnd": [{ "hooks": [{ "type": "command", "command": "~/.config/omarchy/plugins/priard.spacedock/hooks/agent-hook end", "async": true }] }]
  }
}
```

Any other agent can report the same way:
`omarchy-shell spacedock agent <session> <working|waiting|done|end> <pid,pid,...>`,
where the pids are the agent's process and its ancestors, nearest first. The
badge goes on the nearest one that owns a window. An agent whose first pid
dies is dropped within 20 seconds.

## Translations

Copy `i18n/en.json` to `i18n/<code>.json` (the code Omarchy uses in
`~/.config/omarchy/language`) and translate the values; keep `%1` holes.
`node --test tests/` checks the keys.

## License

MIT, © 2026 Lukasz (priard).
