# Changelog

All notable changes to Spacedock. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

## [0.5.0] - 2026-12-08

### Added

- Workspaces 1–5 always get a section, even with nothing pinned or running
  there, like on Omarchy's bar; "Show workspaces 1–5" in the settings
  turns it off.
- A workspace with one app shows it as a full-size icon instead of a stack;
  "Fold workspaces with one app" in the settings folds it as before.
- A click on a folder inside a folder popup steps into it instead of opening
  the file manager. The path on top leads back to any folder on it, as do
  ‹, Backspace, Alt+Left and the mouse's back button; a fan shows a
  subfolder as a grid, and "Open in Files" opens the folder you are in.
- An app dragged out of Omarchy's app launcher can be pinned anywhere on the
  dock: the dock comes up, a folded section or shelf held under the app opens,
  and the icons part to make room where it will land, with an outline of its
  place. Dropped, it pops into that place.

### Fixed

- File kind icons (archives, programs, spreadsheets) no longer show on a
  black square or with cut shapes: they are drawn once by librsvg.
- A folder popup opens at once: an unchanged folder no longer rebuilds its
  view, and pictures are no longer decoded from the full-size files.

### Changed

- Settings sorted anew: Layout is gone. Workspaces holds everything about
  sections (workspaces 1–5, folding, previews, labels), the shelf has its own
  page, and the apps button moved to Behavior.
- Folded sections and the shelf no longer move under the pointer: the item
  under it keeps its place while sections open, nothing folds until the
  pointer leaves the dock and its popups, and only then does the dock fold
  and slide back to the centre in one move. A
  workspace preview shows at once where its section will be when open, with
  window places read before it shows, and fades in; each window's picture
  fades in over its icon.
- A small gap between apps in a section and on the shelf.
- Windows in a workspace preview stand apart instead of running together.
- Thumbnails of pictures, PDFs, HEIC/RAW photos and videos are made in the
  background (vips, ffmpegthumbnailer) and kept in
  `~/.cache/spacedock/thumbs`; each shows up as it is ready. Those unused
  for two months are removed.

## [0.4.0] - 2026-12-08

### Added

- Behavior: a switch for Omarchy's own dock, so the two do not overlap.
  Turning it back on restores the visibility it had.
- Settings in pages with a sidebar: Appearance, Icons, Behavior, Layout,
  Workspaces, Folders, About. Choices show as buttons under their title.
- Appearance: background (theme, bar, black, accent tint, none), opacity,
  blur of what shows through, border, corner radius.
- Icons: size, an icon set for the dock alone (Omarchy's sets or the apps'
  original icons, drawn in the theme's colours), hover effect (grow, lift,
  glow, none) and attention: an app whose window asks for it bounces or
  pulses until you look at it, and a folded workspace's label turns to the
  warning colour.
- Auto-hide: always, or smart (only while a window reaches under the dock).
  A hidden dock comes back when the pointer rests on the bottom edge.
- Folder contents, as macOS's dock shows them: right-click a folder to sort
  it (date added, modified, created, name, kind), show it as a folder or as
  a stack of its newest files, and view its contents as a fan, a grid, a
  list or automatically (a fan while it fits, else a grid). A click shows
  the contents; a click on a file opens it.
- Drop files on an app's icon to open them with it: only apps whose desktop
  file lists the files' types take them (others dim), and in a section they
  open on its workspace. Drop files on a folder to copy them in; a taken
  name gets a number. A drag of files brings a hidden dock up.
- Drag a file out of a folder popup onto an app's window (a picture into a
  chat), another folder or an icon on the dock.
- Quick Look: Space over a file in a folder popup shows it (pictures, the
  start of text files, else the file's icon, with name and size); moving to
  another file shows that one; Space or Escape closes it.
- The shelf folds into a stack like the other sections (running apps on
  top) and opens while the pointer rests on it, during a drag or while one
  of its apps has the menu open. Settings > Layout > Fold the shelf, off to
  keep it open.
- The apps button opens the Omarchy menu or Omarchy's app launcher (the
  grid its own dock opens), or is hidden: Settings > Layout > Apps button.
  A right click on the dock's empty space opens the settings.
- A line in each workspace section parts its pinned apps from apps that only
  run there.

### Changed

- Folder popups open at once with many files: the grid and the list build
  only the cells in sight, pictures come from the thumbnail cache a file
  manager keeps, and file kinds use Adwaita's sharp icons. The grid is
  sized from the screen, wide rather than tall, scrolls past half the
  screen's height and shows the first 120 files with a link to the rest.
- The icon set's default is named Theme: the set picked in Omarchy's menu
  (Look > Icons). Dock icons now resolve through Omarchy's app library, so
  they follow that choice and theme switches.

### Fixed

- Icons under a folded stack no longer show their name when the pointer is
  on the stack.

## [0.3.0] - 2026-12-01

### Added

- Workspace previews: rest the pointer on a workspace that is not in front
  and a live picture of it opens above its section, windows where they are
  on screen. Click a window to focus it, or around them to go to the
  workspace. An empty workspace shows the apps its label would start.
  Switch in settings (`"previews"`).
- Agent badges: a terminal running a coding agent shows a spinning arc while
  it works, a pulsing "!" when it waits for you and a check when it is done
  (gone once you look at it). A folded workspace carries the badge too, and
  its label turns to the warning colour while an agent there waits.
  `hooks/agent-hook` reports from Claude Code; other agents can call
  `omarchy-shell spacedock agent <session> <state> <pids>`.

### Fixed

- Moving windows to another workspace by drag did nothing: window addresses
  came without their `0x` prefix.

## [0.2.0] - 2026-11-30

### Added

- Settings panel: the shelf and folding switches, workspace labels, folders
  (add and remove), and an About section with the version and the licence.
  Open it from the menu button's right-click menu or with
  `omarchy-shell spacedock settings`.
- Translations: the dock follows Omarchy's display language. Polish is the
  first one; strings live in `i18n/<code>.json` and fall back to English.

### Fixed

- Several config changes in a row no longer undo each other.

## [0.1.0] - 2026-11-30

First version, written from scratch.

### Added

- A dock along the bottom edge split into workspace sections: each one holds
  the apps pinned to that workspace and the apps running there unpinned.
- Sections for every workspace with pins or windows, plus the one in front.
- Clicking an app in a section focuses its window there (again: the next
  one), or goes to that workspace and starts the app.
- Clicking the label of an empty workspace starts all of its pinned apps.
- A shelf of apps that open on the workspace in front (`"shelf": false` hides
  it and keeps its pins).
- Sections other than the one in front collapse into a stack of icons and
  open out on hover (`"collapse": false` keeps them open).
- Drag an app onto a section to pin it there and move its windows along, onto
  the shelf to pin it there, or off the dock to unpin it.
- Right-click menu: pin to this workspace, pin to the shelf, unpin, close.
- Window dots, with a bar for the focused window; an app name above the
  hovered icon.
- The Omarchy menu button and pinned folders.
- Custom workspace labels (`labels` in the config).
- `~/.config/omarchy/spacedock.json`, reloaded on save; a file broken by hand
  is never overwritten.
- Tests for the dock's model (`node --test tests/`).
