# Spacedock tests

Run `node --test tests/` from the plugin root. The benchmark tests sample
their own Node process. The popup test skips if Sway, Quickshell or Omarchy's
Commons module is absent.

With Qt 6 `qmltestrunner`, `tests/dock-geometry.test.mjs` exercises the dock
at different widths, including overflow, shadow visibility, layout changes
and replacement of a drive or Taildrop recipient during a drag.
`tests/live/settings.test.mjs` uses an offscreen Quickshell and a temporary
home to verify consecutive edits, malformed JSON and delayed workspace
confirmation after a worker timeout.
`tests/live/pin-drop.test.mjs` uses that store with fake windows to exercise
a conflicting save followed by consecutive workspace drops. Static checks
cover plain-text rendering and how QML passes arguments to shell helpers.

## Quickshell popup test

```sh
node --test tests/live/popup.test.mjs
```

Run as a regular user with Sway, Quickshell and Omarchy installed. The test
starts a private headless Sway with one 1280×720 output, software rendering,
a temporary home and a private runtime directory. It passes no desktop session
environment or input devices to the compositor. It starts its own Quickshell
and uses the installed Commons module with a stub for its startup hyprctl query.

The first fixture compiles Spacedock's entry point without starting its services.
It runs the actual DockWindow and DockOverlay with synthetic data, opens the
menu and folder at opposite edges, switches from fan to grid, checks Quick
Look placement and waits for idle overlay removal. No key or pointer input,
file actions, captures or shell IPC are needed. Sway cannot test Hyprland
focus grabs. A missing Hyprland connection is expected in this isolated run.

The second fixture starts the entry point with a temporary home, synthetic
application library and local folders. It checks startup, opens a subfolder,
changes a file and a desktop entry under the same watcher and switches to
another folder. It needs `inotifywait` and Python GObject bindings.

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
  A short upward drift alone does not establish a leak.
