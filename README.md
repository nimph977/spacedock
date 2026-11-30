# Spacedock

A dock for [Omarchy](https://omarchy.org) split into workspaces. Every
workspace gets a section with the apps that live there; the one in front is
open, the rest fold into small stacks.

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
- **Shelf.** Apps that open on whatever workspace is in front.
- **Drag** an app onto a section to pin it there: its windows from the section
  it came from move along. Onto the shelf to pin it there; off the dock to
  unpin it. Right-click for the same, and to close an app's windows.
- **Collapse.** Sections other than the one in front fold into a small stack
  and open out when you rest the pointer on them or go to the workspace.
- The **menu** button opens the Omarchy menu; **folders** open in the file
  manager.
- **Previews.** Rest the pointer on another workspace to see it live; click
  a window to jump to it.
- **Agent badges.** A terminal running a coding agent shows whether it works,
  waits for you, or is done (see [Agent badges](#agent-badges)).
- **Settings** (right-click the menu button, or
  `omarchy-shell spacedock settings`): the switches, workspace labels,
  folders and About.
- **Your language**: follows Omarchy's display language (English, Polish).

![The settings panel in Polish](docs/screenshots/settings-pl.png)

![A live preview of workspace 5 above its section](docs/screenshots/preview.png)

![Agent badges: waiting on workspace 2, working in Thunderbird](docs/screenshots/agent-badges.png)

## Config

`~/.config/omarchy/spacedock.json`, reloaded on save; the settings panel
writes the same file:

```json
{
  "shelf": true,
  "collapse": true,
  "pins": { "shelf": ["zen"], "3": ["org.mozilla.Thunderbird", "mattermost-desktop"] },
  "labels": { "3": "✉" },
  "folders": [{ "path": "~/Downloads", "name": "Downloads", "icon": "folder-download" }]
}
```

Pins are desktop ids. `shelf: false` hides the shelf (its pins are kept),
`collapse: false` shows every section open. `labels` replaces a workspace's
number (up to 4 characters). Folder icons are Adwaita `places` names.

## Install

```sh
omarchy plugin enable priard.spacedock
```

## Tests

```sh
node --test tests/
```

## Agent badges

Add the reporter to Claude Code's hooks in `~/.claude/settings.json` (merge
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
