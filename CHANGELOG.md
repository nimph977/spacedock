# Changelog

All notable changes to Spacedock. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Fixed

- Clicking an app in the dock raises its window above other floating windows
  on the workspace instead of only focusing it.

## [0.13.1] - 2026-12-17

### Changed

- The dock sits 5 px above the bottom of the screen by default. Changing icon
  spacing keeps the same bottom margin and shadow width.

### Fixed

- Softened the dock shadow and removed the bright speckles and dark rim
  around translucent docks on light backgrounds at fractional display scales.
- Wallpaper sampling now limits image size, memory use and processing time.
  If a sample exceeds these limits, the dock uses the theme background for contrast.

## [0.13.0] - 2026-12-16

### Added

- The first time Spacedock runs, the shelf starts with the apps pinned to
  Omarchy's dock, in the same order. Existing settings are left alone.

### Fixed

- Sliding the pointer along the screen's bottom edge under a revealed
  dock no longer makes it jump down and back up.

## [0.12.1] - 2026-12-16

### Changed

- A fresh install hides the dock while a window reaches under it
  (smart auto-hide). A saved **Auto-hide** choice still wins.

## [0.12.0] - 2026-12-16

Follow Omarchy 4.6's workspaces per monitor and keep the dock blurred.
A fresh install now starts with a compact, see-through dock. Settings
you have saved carry over.

### Changed

- A fresh install starts compact, with the theme's background at 36%
  opacity, blur and a shadow, no border, the app grid as the first button
  and tailnet machines folded into one icon. Each of these is a setting,
  and a saved choice wins.

### Fixed

- The dock on each monitor shows that monitor's own block of Omarchy's
  workspaces, numbered 1–10 as on the bar. Before, a laptop whose block
  was 11–20 showed empty workspaces 1–5 next to 12 and 13.
- Blur works again with Omarchy's own dock turned off. Omarchy 4.6 only
  turns Hyprland's blur on for its glassy dock, bar or windows, so with
  **Blur** on Spacedock now asks for the same glass, also after Hyprland
  reloads its config.

## [0.11.0] - 2026-12-16

Pin folders from Files and choose how much space the dock takes up.
This release also improves contrast on busy wallpapers and reduces the
time it takes to list large folders. Existing settings carry over.

### Added

- **About** describes the Quickshell plugin and links to
  [@priard on X](https://x.com/priard) next to the source code.
- Drag a local directory from Files to **+ Pin folder** above the dock to
  add a shortcut. Dropping on an existing folder still copies into it.
- **Appearance → Spacing** offers **Compact** for closer icons and
  **Extra compact** for a narrower, shorter dock with less padding
  around the same size icons. The default remains **Relaxed**.

### Changed

- With the background hidden, more of the blurred wallpaper shows
  through the active workspace. Its indicators adjust for contrast.
  Choosing **None** removes the dock and workspace outlines and hides
  the border switch. Appearance explains which corners still change.
- Folded workspaces and the shelf show up to three larger, fully opaque
  icons, with more of each icon visible.
- Folders and Trash follow Omarchy's app icon colours even on bright
  wallpaper. Their outlines adapt to the surface underneath.
- An app that opens on a workspace grows into its row, and one that
  closes shrinks away, while the dock widens or narrows with it instead
  of jumping.

### Performance

- Load popups, settings, Trash, Taildrop, icon stacks and thumbnail masks
  on demand to reduce startup work and memory use.
- Start reading a folder while its popup opens. Sort entries in two stages,
  check the thumbnail cache with fewer filesystem calls and reuse a single
  helper to locate and verify watched folders.
- Reduce work when matching app icons and checking agent status.

### Fixed

- Image thumbnails stay visible when Qt uses software rendering.
- Restoring the dock background now restores blur across the whole dock
  when **Appearance → Blur** is on. The rounded corners follow the dock
  as it moves and resizes.
- Dropping an app from Omarchy's launcher after a monitor disconnect or
  wake-up no longer leaves the dragged icon blocking clicks across the desktop.
- Clicking Trash now opens the default file manager reliably (including
  apps such as Flea that exit on a closed stdout/stderr pipe) by
  detaching standard streams to `/dev/null` before launching.

## [0.10.1] - 2026-12-15

This release fixes drops that could reach the wrong target, improves
recovery after interrupted workspace moves and Trash operations, and
reduces work when opening large folders.

### Upgrade notes

- Existing settings carry over. Shortcuts with a `..` path component
  stay saved but hidden. Use the intended absolute folder path instead.
- Apps that accept only one file per launch now accept one file per drop.
  Multi-file drops require a standalone, unquoted `%F` or `%U` in `Exec`.

### Added

- A repeatable benchmark compares startup and idle CPU, memory, folder
  opening times and agent scans against a recorded reference. It runs
  on a private display with synthetic data. A separate cache test
  exercises 50,000 distinct window classes.

### Performance

- A closed stack avoids a second scan at startup. Sorting by name or
  kind skips metadata reads for most files outside the visible list.
- Agent badges and process scans share the same window lookup. The dock
  keeps up to 256 recent window classes in memory.
- Benchmark comparisons include CPU seconds and time-weighted averages
  for the shell and its reaped children, including brief bursts of work.

### Fixed

#### File handling and recovery

- A file drop keeps its original target if the dock moves or devices
  change. A different app, drive, Trash or Taildrop recipient must be
  selected deliberately. Cancelling a drag releases the target.
- Taildrop preserves line breaks in names picked from the file dialog
  and checks the recipient again after file selection or packing.
  Drops work while a group finishes opening.
- Drive copies check the open destination against the selected disk
  and mount. Failed copies clean up read-only subfolders and report
  any remaining temporary directory. A temporary inventory error
  keeps the drive icons in place while the dock retries once.
- Emptying Trash stops if a folder leaves the confirmed tree. Recovery
  keeps restore information when the outcome is uncertain and handles
  reused names. An interrupted final removal or an offline drive no
  longer blocks a new confirmation for available items. Confirmation
  defaults to Cancel, ignores accidental double-clicks and reports
  partial deletions.

#### Workspaces and menus

- Workspace moves keep their own results across lost replies. The dock
  restores layouts after rejected moves and retries interrupted layout
  updates after repairs. A temporary lock no longer disables saving.
  The dock starts in read-only mode if syncing layouts takes too long.
  Unreadable settings pause new edits until the file can be verified.
  Rapid pin changes keep the right windows together even when the
  workspace view lags or the next save fails.
- Context menus retain the keyboard selection when windows move or
  change focus. The selected row stays in view, and closing a menu
  restores folder navigation. **»** follows the selected item across
  updates, distinguishes shortcuts to the same folder and refreshes
  device addresses. Clicking the visible part of a clipped menu row
  works for ordinary actions.
- Dialogs count toward smart auto-hide. Sleeping monitors release the
  menu focus grab. The dock returns on wake without a workspace change.
  Previews favor recently focused windows and stop if display power
  cannot be confirmed. Attention requests survive delayed focus updates,
  including a switch to an empty workspace. Collapsed groups and drop
  gaps fit within the dock.

#### Folders, launchers and icons

- Folder popups adapt to small displays. Folder watches recover after
  interruptions and follow replaced paths and aliases. Thumbnail jobs
  continue after a timeout, refresh stale images and preserve scrolling.
  Quick Look stays readable on narrow displays and updates when a link
  changes. Editing folders and drive options preserves extra fields.
  You can drag files out of folders whose paths include repeated
  slashes or `.` components.
- The app grid keeps full desktop IDs, names and icons in sync with
  the dock, including icons replaced at the same path. Removing a
  shortcut targets the selected file even for IDs ending in `.desktop`.
  Launcher edits preserve window matching, local terminal overrides,
  login environment and terminal arguments. Missing executables are
  checked again. Steam shortcuts support Flatpak run options.
- File drops ignore unrelated launcher edits.
- Qt checks SVGs before they enter the icon cache. A failed refresh keeps
  the last working icon visible for the same app. A stack slot reused
  for another app no longer shows the previous app's icon on failure.

#### Agent status

- Agent badges keep updating as other windows change. The scanner
  shares time across herdr sessions, retires stale results and pauses
  while displays sleep. A stale check cannot discard a newer report.
  Opening a terminal acknowledges completed tasks alongside active ones.
  Completion badges follow the owning terminal when its process ID
  arrives late or is no longer shared.
- Agent menus prioritize pending decisions and validate the chosen
  session even after the list changes. Late responses respect newer
  focus choices. T3 Code keeps its badge during temporary database errors
  and no longer repeatedly reads an idle WAL database. Versioned Cursor
  processes and session names such as `__proto__` are recognized.

## [0.10.0] - 2026-12-15

### Added

- **Trash** at the right end of the dock tracks the system Trash, with
  empty and full icons and an optional count. Drop files or folders to
  trash them or click to open Trash in your default file manager.
  Right-click to restore items in Folio or empty Trash after confirmation.
  Dropping a dock shortcut only unpins it.
- A **»** menu keeps items reachable on crowded screens. Spacedock first
  tightens gaps, folds inactive groups and reduces icon size.
- Right-click an app with several windows to choose a window. The shelf
  includes workspace numbers.
- **Settings → Appearance → Dock shadow** adds a soft shadow under the
  dock. It defaults to off and only appears with a visible background.
- `omarchy-shell spacedock apps` toggles the app grid even if its button
  is hidden.

### Changed

- **Settings → Extras** groups Trash, tailnet machines and removable drives.
  Drive sorting, display and view can now be set with no drive attached.
  The previous `settingsPage tailnet` shortcut opens Extras.
- Folder scans sort outside QML, use bounded results, distinguish failures
  from empty folders and flag partial listings. Quick Look and thumbnails
  limit decoding work and reuse current desktop thumbnails where possible.
- Previews preserve aspect ratios and stream at most four windows. Sleep
  or a missing output stops capture. A scratchpad hides only its own dock.
- Attention requests wait 150 ms for focus or closure. Pulsing settles
  into a steady mark.
- Agent detection checks bounded process subtrees and skips shared PIDs.
  Focus changes no longer launch a fresh scan.

### Fixed

- Spotify's Papercraft icon has dark waves in the dock. Desktop icons
  and custom artwork keep their original colors.
- Folded workspaces and the folded shelf now show the whole agent badge,
  even when it pulses or the stack bounces.
- Folded groups open during file drags. The dock checks the drop target
  again when windows or screen dimensions change. It skips animations
  that could push icons off screen. The **»** menu follows reordered
  folders, closes stale actions and regains keyboard focus on reopening.
- Changes to an existing desktop entry refresh icons and pins. Unique
  web hosts (including intranet names), terminal app IDs and Steam game
  IDs can resolve missing matches, including Flatpak Steam shortcuts.
- Eject verifies disk identity, mounts and encrypted volumes before each
  operation. Unsupported active RAID and LVM mappings stop removal.
  The safe removal notification requires successful power-off.
  All drop targets validate local file URLs. App drops recheck file types
  and the launcher via GIO, then wait for the requested workspace.
  Folder copies preserve existing files and symlinks, even when adding a
  number requires shortening a long filename.
- Trash checks for edits again after reserving a file for removal.
  It rejects drops from its own storage and reports file manager errors.
- Taildrop checks the selected device and cancels incomplete batches.
  It stages files before sending. Folder archives preserve unusual names,
  including line breaks. A new peer or drive taking the same position
  cannot inherit the previous target's drop.
- Live previews wait for a fresh power-state check on both displays.
  A missing or delayed response leaves app icons in place.
- Labels display filenames, paths and window titles as plain text.
- Settings writes check for conflicts and retain the last readable
  configuration. Workspace moves keep a recovery record in case a write
  or an IPC reply is interrupted. The dock checks for late confirmations
  and keeps unrelated settings edits when reconciling pins. Failed icon
  renders leave the existing cache intact.
- Dragged apps move their windows only after a successful pin save.
  Closing a group skips windows that have left it. Workspace labels can
  activate workspaces above 99. Attention requests can arrive just before
  the corresponding window appears.
- Editing folder shortcuts preserves unknown fields and hidden entries.
  Downloads uses the same default view and sorting as other folders.
- Open folders keep updating during frequent writes. Stacks reserve room
  for the full listing. File names follow the system's sorting language.
  Quick Look and thumbnails discard stale versions after a file changes.
  A failed helper start no longer blocks later requests.
- Slow herdr sessions share the scan budget. The menu follows the
  strongest agent state. T3 Code badges include pending requests beyond
  the menu limit. Shared terminal processes stay ambiguous on a scratchpad.

## [0.9.1] - 2026-12-15

### Fixed

- **Workspaces after monitor sleep.** On Omarchy 4.6.1, windows on
  workspaces 1–6 can return on 2–7 while pins stay in place. An optional
  Hyprland helper prevents this shift when the last display disconnects.
  It leaves Omarchy in control when it already excludes `FALLBACK`.

Follow the [setup instructions](https://github.com/priard/spacedock/blob/v0.9.1/README.md#workspaces-after-monitor-sleep)
to enable the helper. Installing the dock alone leaves your Hyprland
configuration unchanged. If windows have already shifted, move them
back manually.

## [0.9.0] - 2026-12-14

### Added

- **Drag a workspace by its number** to reorder it on the dock.
  Neighbouring sections slide aside to show where it will land.
  Release outside the workspace row to cancel.
- Drop **4** before **1** and `Super + 1` now takes you to the former
  workspace **4**. Hyprland renumbers the workspaces and keeps the
  same window focused. Open windows, pinned apps and saved Omarchy
  layouts move together.
- Reordering works with empty sections and sections that only have pins.
  Only visible numbers in the same monitor's block of ten take part.

## [0.8.1] - 2026-12-11

### Changed

- Shrink the permanent dock window to the bar and tooltip height, moving
  previews, folder popups, Quick Look, context menus, drag ghosts and poof
  smoke into a lazy overlay window (`DockOverlay.qml`) that unloads when idle;
  the Settings panel is also loaded on demand and `AppGridHost` reuses the
  shell's `appLibrary` when provided.
- Replace idle polling with event-driven watches: one `inotifywait` watches
  Omarchy's state directory, workspace layouts and stack folders (removing the
  15-second backdrop and 30-second folder timers); T3 Code's database is
  watched on disk instead of queried every 3 seconds; `scripts/agents.py` scans
  `/proc/*/stat` in a single pass with `python3 -S`, filters to matching agents
  and backs off when idle; `tailscaled`'s local socket is queried directly; all
  periodic work and looping animations pause while displays are asleep.
- Stop animations and hide scene-graph nodes inside collapsed sections,
  collapsed shelves, hidden dock bars and empty drop gaps; replace `Canvas`
  spinner buffers in `AgentBadge` with a lightweight GPU-rotated SVG; free the
  previous texture buffer after `SmoothIcon` swaps; disable image caching on
  transient Quick Look and folder popup thumbnails; list and thumbnail folders
  lazily.
- Speed up `Model.js` (linear-time section/shelf grouping, O(1) extension maps,
  cached `Intl.Collator`), memoize generated SVG art and desktop-entry lookups,
  isolate `FileThumb` thumbnail updates per entry, load app MIME types lazily
  with a single `grep` pass in `scripts/app-mimes.sh`, and prune thumbnail
  caches at most once a day with nice-capped concurrency in `scripts/thumbs.sh`.

## [0.8.0] - 2026-12-11

### Added

- Every coding agent Omarchy installs from its menu is recognised, not only
  Claude Code: a terminal running one carries the agent's icon in its corner,
  drawn by the icon set in use, and the agent's state on its badge as herdr
  reports it (Omarchy hooks herdr into each agent it installs), with nothing
  to set up. Right-clicking a terminal showing a herdr session lists its
  agents with their states; one opens in its pane.
- T3 Code's threads on its icon: a "!" while one asks a question or an
  approval, or failed; a spinning arc while they work, counting them past
  one; a check when one finished and has not been opened since. Its
  right-click menu lists the latest threads with their states.
- "Agent status" and "Agent icons" switches on the Icons settings page.

### Fixed

- Solid dock icons (folders, drives and tailnet machines) now fit their accent
  and cut-out glyph directly against the dock's backdrop instead of the file
  card paper, so switching to a bright or warm wallpaper no longer turns them
  dark-on-dark; file-extension badges keep readable text on darkened accents.
- Theme and wallpaper switches resample the backdrop tone and reload
  `colors.toml` at once instead of waiting on a four-second poll, and clear
  the previous theme's tone immediately so light-to-dark switches do not leave
  unreadable text or dots.
- Icon set redraws stage into a temporary directory and swap atomically, with
  separate cache revisions for desktop and dock-owned icons, preventing reload
  races and the 1.5-second apps-button recolour lag on theme switches; dock
  icons double-buffer async reloads so they never flash blank while decoding.
- The Hyprland blur rule disables itself when the dock has no background card,
  scales `ignore_alpha` with the dock's opacity to avoid corner fringe, and
  avoids re-applying an unchanged rule after `configreloaded`; dock-drawn icons
  enable smooth mipmapped scaling.

## [0.7.0] - 2026-12-11

### Added

- Plugged-in drives on the dock: USB sticks, drives and SD cards show up
  in a section of their own at the dock's very end as soon as Omarchy
  mounts them, as a USB stick in the
  theme's accent, and work as folders do: a click shows their contents,
  files dropped on one are copied onto it, and the right-click menu sorts
  and shows them as a folder's does (one choice for every drive). The menu
  also opens a drive in Files and ejects it: everything on it is unmounted,
  locked if encrypted and the disk powered off, and a notification says it
  can be pulled out, or why it could not be ejected. A switch on the
  Folders settings page hides them. A drive comes in as if plugged in, its
  room opening and the stick rising into it; ejected or pulled out, it sinks
  into the dock and its room closes after it.

## [0.6.0] - 2026-12-11

### Added

- The tailnet's online machines sit at the dock's end while Tailscale runs.
  Files or folders dropped on one are sent with Taildrop (a folder as a
  .zip, since Taildrop carries files only); a click shows its menu: open
  it in Omarchy's Files over sftp, send files, or copy its name, DNS name,
  IPv6 or IPv4. Each machine is drawn as the folders on the dock are, a
  paper screen in the theme's accent with its OS cut into it. The group
  folds into the Tailscale mark above three machines, or always or never,
  as set on the new Tailnet settings page.
- The apps button and the folded tailnet's Tailscale mark are drawn by the
  icon set in use, in the theme's colours, as the apps beside them are:
  Papercraft gets a grid of paper squares and its Tailscale icon. Sets
  without a drawing of their own keep the plain glyphs.
- The apps button's right-click menu, and the dock's, switch smart
  auto-hide on and off without opening the settings.
- A menu entry can open a submenu in the menu's place, topped by a row
  back to the menu it came from.
- Animations on the Behavior settings page: Theme (the default) follows
  Omarchy, so `omarchy toggle animations` stills the dock too, now including
  the attention bounce and pulse and the agent badges, which ignored it;
  Reduced runs every transition in half the time; Off stops them all.
- A pinned app or a folder pulled off the dock shrinks as it is let go of
  and vanishes in a puff of smoke, as a widget pulled off Omarchy's bar
  does. Folders can now be dragged off too; an unpinned app that still runs
  stays on its workspace.
- The dock's labels, dots, accents and warnings stay readable whatever the
  theme and wallpaper: each colour is checked against the dock's see-through
  fill laid over the wallpaper under it, and nudged lighter or darker only
  as far as it takes to read (4.5:1 for text, 3:1 for marks).
- Folders and file cards stand off the folder popup and the dock on any
  theme: their paper keeps 2:1 against what it lies on, and the glyphs and
  kind colours drawn on it 3:1 against the paper.
- "Layout under the number" on the Workspaces settings page marks each
  workspace's layout on the line of the apps' dots, as Omarchy's bar does:
  a small square tiles, a circle scrolls, a triangle floats, each in its
  theme colour (blue, green, magenta). It follows Super + L at once.

### Changed

- With Hyprland's rounding at 0 everything the dock draws goes square, as
  Omarchy's own UI does: menus, popups, previews, Quick Look, the settings
  card with its switches and sliders, labels and indicator dots. With
  rounded corners nothing changes.
- The dock's corners are a choice in the settings: Theme (the default)
  follows Omarchy's window rounding, Rounded takes the radius slider, Square
  has none. The active workspace's highlight is rounded with the dock, its
  corners concentric with the dock's: the dock's radius less the padding
  between them, so the two curves stay evenly apart and the highlight goes
  square once the padding is as large as the dock's radius. The dots under
  the icons follow the same choice, round on rounded corners and square on
  square ones.
- Files and folders in folder popups and stacks are drawn as Omarchy's Files
  draws them, in the theme's colors.toml: a page with its extension on a
  badge in the kind's colour, a card with the kind's glyph for archives and
  programs, a disc, a waveform or a reel, and folders as a quiet card.
  Thumbnails round their corners with the theme. A folder on the dock is a
  full-size folder in the accent, and a stack's files are as tall as an app
  icon, so both match the icons around them.
- A pinned app that is not running is no longer dimmed; the dots under it
  say whether it runs, as on macOS. A folded workspace, which has no dots,
  still dims while nothing in it runs.
- An app asking for attention bounces a few times and then rests, as on
  macOS, instead of bouncing until it is seen; the workspace label stays in
  the warning colour until then. A folded workspace or shelf bounces as a
  whole, so the ask shows there too.

### Fixed

- Apps whose desktop entry names their icon differently from Omarchy's icon
  set (T3 Code, herdr) take the set's icon in the theme's colours, found by
  their app id.
- A bouncing icon is no longer cut off at the top of its row.
- A click on a folded workspace while it is still opening out goes to that
  workspace, instead of being lost; its apps take clicks once it is open.

### Removed

- Workspace labels: a workspace always shows its number, as on Omarchy's
  bar. `labels` in the config is ignored, and its settings are gone.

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
