# Spacedock tests

Run `node --test tests/` from the plugin root. The benchmark tests sample
their own Node process or a private Quickshell for the cache probe.
The popup test skips if Sway, Quickshell or Omarchy's
Commons module is absent.

With Qt 6 `qmltestrunner`, `tests/dock-geometry.test.mjs` exercises the dock
at different widths, including overflow, shadow visibility, layout changes
and replacement of a drive or Taildrop recipient during a drag. Additional
cases check the Trash confirmation at double scale on short displays.
The same suite checks all three spacing options, folded stacks, the blur region after
the dock moves and drag targets for pinning versus copying a directory.
`tests/live/settings.test.mjs` uses an offscreen Quickshell and a temporary
home to verify consecutive edits, malformed JSON and delayed workspace
confirmation after a worker timeout.
`tests/live/pin-drop.test.mjs` uses that store with fake windows to exercise
a lost reply, conflicting saves and consecutive workspace drops. Static checks
cover plain-text rendering and how QML passes arguments to shell helpers.

The drive, Taildrop and Trash tests use temporary files and stand-ins for
the system services. They exercise mount replacement, names containing
line breaks, a failed inventory read followed by a confirmed removal,
interrupted cleanup and recovery on a reconnected volume.
The offscreen tests cover moving drop targets, keyboard selection during
menu updates, replacement of watched paths and thumbnail timeouts.
The monitor tests simulate silent power changes on one or both outputs.
They check that the dock refreshes a sleeping output after a popup
closes and that the refresh timer stops once the display is awake.

`tests/live/t3-watch.test.mjs` uses Node with `node:sqlite`, Quickshell
and `inotifywait`. It creates a temporary database for each journal mode
(WAL and DELETE) and checks that a read does not trigger a further read.
It also verifies that a later write still refreshes the dock.

## Quickshell popup test

```sh
node --test tests/live/popup.test.mjs
```

Run as a regular user with Sway, Quickshell and Omarchy installed. The test
starts a private headless Sway with 1280×720 or 540×960 outputs, software rendering,
a temporary home and a private runtime directory. It passes no desktop session
environment or input devices to the compositor. It starts its own Quickshell
and uses the installed Commons module with a stub for its startup hyprctl query.

The first fixture compiles Spacedock's entry point without starting its services.
It runs the actual DockWindow and DockOverlay with synthetic data, opens the
menu and folder at opposite edges, switches from fan to grid, checks Quick
Look placement and scroll retention, and verifies the layer-shell keyboard mode when a device
menu replaces **»**. It then waits for idle overlay removal. No key or pointer input,
file actions, captures or shell IPC are needed. Sway cannot test Hyprland
focus grabs. A missing Hyprland connection is expected in this isolated run.

The second fixture starts the entry point with a temporary home, synthetic
application library and local folders. It checks startup, opens a subfolder,
changes a file and a desktop entry under the same watcher and switches to
another folder. It replaces both watched directories and verifies subsequent
edits. It also checks that changing a drive option preserves
other fields on disk. It needs `inotifywait` and Python GObject bindings.

The appearance fixture switches between a transparent and a filled dock,
checks the visible settings and verifies that a directory shortcut and
extra compact spacing reach the temporary configuration file. It also checks
the About links in English and Polish with a local stub for `xdg-open`.

The grid fixture uses `swaymsg` on a private socket to disconnect one of
two outputs. It drops an app from Omarchy's grid onto the remaining dock,
checks the saved pin and verifies the grid closes after a drop, cancellation
or callback error. It also checks desktop ids, live edits and TUI launches.

## Repeatable dock benchmark

Run this from the plugin root on an otherwise quiet Omarchy desktop.
Keep reports outside the plugin tree to avoid reloading the shell.

```sh
reports=$(mktemp -d)
tests/bench/scenario.py run > "$reports/candidate.json"
tests/bench/scenario.py compare "$reports/candidate.json"
```

The default reference is [baseline.json](bench/baseline.json), recorded
after the post-0.10.0 fixes. The report includes a SHA-256 fingerprint
and the line count of the runtime QML, JS, scripts and hooks. This
distinguishes uncommitted changes with the same manifest version.
The benchmark never rewrites the reference. To test a different revision
on the same machine, use the same runner for both trees.

```sh
mkdir "$reports/reference"
git archive v0.10.0 | tar -x -C "$reports/reference"
tests/bench/scenario.py run --root "$reports/reference" > "$reports/reference.json"
tests/bench/scenario.py compare "$reports/reference.json" "$reports/candidate.json"
```

Each of five sessions starts a new Quickshell with the real dock, private
home, 128 synthetic launchers, 12 shelf pins and one 1280×720 headless
Sway output. Run as a regular user with the popup test dependencies,
inotifywait and pacman. Rendering is software-only. The app library is
a stub. Animations, drives, Trash, Tailnet and live agent services are off.
This measures the **test shell and its helpers**. It excludes Sway,
real application windows, GPU capture and the rest of the Omarchy shell.

- Startup CPU includes the initial stack scan, watch installation and
  2.5 seconds of settling. Idle CPU covers the next six seconds as a
  percentage of one core. Zero can mean less than one clock tick.
  CPU includes active descendants and reaped workers. Detached processes
  that leave the tree are outside the measurement.
- Each batch opens and closes a stack ten times. The folder contains
  5,000 empty files. The test requires a full scan, 120 model rows,
  a loaded grid and eventual overlay removal. Open latency measures
  the time until the listing arrives in QML. It excludes presentation
  latency. CPU per open includes closing and releasing the overlay.
- PSS apportions shared pages. Private memory counts private clean and
  dirty pages. Both are sampled after idle and after unloading the last
  overlay. Warm growth compares the first and last unloaded batches.
  FD growth counts changes in Quickshell's descriptor count. The helper
  count covers live descendants at the final sample.
- The separate agent scan measures median elapsed time over seven Python
  launches with a synthetic process tree of 32 terminals with agents
  and 32 other windows. It checks all expected results.

The comparison prints medians across sessions and B minus A. With at
least three sessions on each side, **higher** or **lower** means the two
observed ranges do not overlap. This flags changes to investigate, even
small ones. Repeat under similar load before drawing conclusions.
Optional `compare --check` returns 1 for any consistently higher value
and 2 for incompatible reports, including different CPU or package
metadata. It requires three or more sessions on each side.

For a longer memory check use `run --runs 1 --batches 10` and inspect
`batch_private_mib` after every ten opens. Compare only reports with
matching batch counts. A larger first batch can reflect Qt caching.
Run the passive soak below for multi-hour observations on a real desktop.

### Window class cache stress test

Run `tests/bench/scenario.py cache` for a separate JSON report. Use
`--root` to repeat the run against a different plugin tree. An offscreen
Quickshell process resolves 50,000 unique synthetic web app classes
without a catalog refresh. It records private MiB after garbage collection
and cumulative CPU milliseconds every 10,000 lookups. The first sample
is the empty resolver. The fingerprint covers the resolver and its harness.

This deliberately stresses cache retention. Compare the final samples
and CPU cost across repeated runs. Memory includes the Qt runtime and
its allocator, so it can fluctuate even with a fixed cache limit. These
reports are separate from the desktop scenario and its `compare` command.

## Passive resource measurements

Linux and Python 3 suffice. Save reports **outside the plugin tree** because
Omarchy watches that tree for changes.

```sh
reports=$(mktemp -d)
tests/bench/bench.py run > "$reports/a.jsonl"
tests/bench/bench.py run --samples 10 --interval 1 > "$reports/b.jsonl"
tests/bench/bench.py compare "$reports/a.jsonl" "$reports/b.jsonl"
tests/bench/bench.py soak --samples 120 --interval 60 > "$reports/soak.jsonl"
```

Both sampling modes accept `--pid PID`. By default they select the current
user's single Quickshell running `/usr/share/omarchy/shell`. This measures
the **entire shell**, including other plugins. Keep hardware, workload,
sampling intervals and shell uptime comparable. No scenario is driven for you.

- `run` defaults to 10 one-second intervals. `soak` defaults to 120 one-minute
  intervals. Each sample is flushed to stdout as JSON. Ctrl-C keeps completed
  samples. A process exit or PID change ends the run.
- CPU is computed from process ticks over the actual elapsed interval, with
  100% per core. `child_cpu_pct` separately records CPU time for children
  reaped during the interval. This catches short-lived helpers. Work is
  charged at exit and can spike, so compare complete runs too. Detached
  workers that the process never waits for are excluded.
  RSS, proportional memory (PSS), open descriptors and thread
  counts come from `/proc`. Memory is in MiB.
- VRAM comes from `drm-memory-vram` per DRM client where exposed, otherwise
  from `nvidia-smi -q -x` for NVIDIA clients. Driver queries can lengthen short
  intervals. Missing PSS or VRAM is `null`.
- `compare` prints medians, their difference (B minus A), and drift (last
  minus first available sample in each run). Missing values are excluded.
  The whole-run table shows CPU seconds and a time-weighted average
  percentage for the shell and reaped children separately. This captures
  periodic work even when most samples are idle. For older reports it
  estimates seconds from the rounded percentages. A missing interval gives
  an unknown total. A short upward drift alone does not establish a leak.
