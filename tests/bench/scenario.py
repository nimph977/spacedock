#!/usr/bin/env python3
"""Compare the dock in fresh private Quickshell sessions on Linux."""

import argparse
from contextlib import contextmanager
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shutil
import signal
import statistics
import subprocess
import sys
import tempfile
import time

sys.dont_write_bytecode = True  # Never trigger a live plugin reload.
from bench import TICKS, counters

HERE = Path(__file__).resolve().parent
COMMONS = Path("/usr/share/omarchy/shell/Commons")


def fixture(root, home):
    # No inherited session, input devices, system bus, launcher catalog or real disks.
    for name in ("bin", "Downloads", ".config/omarchy", "data/applications", "system/applications"):
        (home / name).mkdir(parents=True)
    (home / "Commons").symlink_to(COMMONS)
    (home / "Dock").symlink_to(root)
    shutil.copyfile(HERE / "scenario.qml", home / "shell.qml")
    (home / "sway.conf").write_text("xwayland disable\nswaybg_command -\noutput * mode 1280x720\n")
    for cmd in "bash sh cat dirname readlink uname fc-match timeout mkdir python3 inotifywait sort".split():
        (home / "bin" / cmd).symlink_to("/usr/bin/" + cmd)
    (home / "bin/hyprctl").symlink_to("/usr/bin/true")
    apps = [f"Fixture{i}" for i in range(128)]
    for app in apps:
        (home / "data/applications" / (app + ".desktop")).write_text(
            f"[Desktop Entry]\nType=Application\nName={app}\nExec=/usr/bin/true\nIcon=fixture\n")
    for i in range(5000):
        (home / "Downloads" / f"item-{i}.bin").touch()
    (home / ".config/omarchy/spacedock.json").write_text(json.dumps(dict(
        trash=False, drives=False, tailnet=False, agentStatus=False, agentIcons=False,
        pins={"shelf": apps[:12]}, motion="off",
        folders=[dict(path="~/Downloads", display="stack", view="grid", sort="name")])))
    bus = "unix:path=" + str(home / "no-bus")
    return dict(HOME=str(home), TMPDIR=str(home), XDG_RUNTIME_DIR=str(home), LANG="C.UTF-8",
                XDG_DATA_HOME=str(home / "data"), XDG_DATA_DIRS=str(home / "system"),
                PATH=str(home / "bin"), DBUS_SESSION_BUS_ADDRESS=bus,
                DBUS_SYSTEM_BUS_ADDRESS=bus, GIO_USE_VFS="local")


@contextmanager
def process(args, home, env):
    with subprocess.Popen(args, cwd=home, env=env, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, start_new_session=True, text=True) as child:
        try:
            yield child
        finally:
            if child.poll() is None:
                os.killpg(child.pid, signal.SIGTERM)
                try:
                    child.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    os.killpg(child.pid, signal.SIGKILL)


def sample(pid):
    # Sample only at quiet boundaries. Account for both living descendants and
    # helpers already reaped by the shell, without adding shared RSS twice.
    proc = Path("/proc") / str(pid)
    stamp = time.monotonic()
    ticks = pss = private = 0
    pending = {proc}
    seen = set()
    while pending:
        path = pending.pop()
        seen.add(path)
        _, own, waited, _ = counters(path)
        ticks += own + waited
        mem = dict(line.split(":", 1) for line in (path / "smaps_rollup").read_text().splitlines()[1:])
        pss += int(mem["Pss"].split()[0])
        private += sum(int(mem[k].split()[0]) for k in ("Private_Clean", "Private_Dirty"))
        for children in (path / "task").glob("*/children"):
            for pid in children.read_text().split():
                pending.add(Path("/proc") / pid)
        pending -= seen
    return dict(time=stamp, ticks=ticks, private=private / 1024, pss=pss / 1024,
                fds=len(list((proc / "fd").iterdir())), helpers=len(seen) - 1)


def agent_scan(root, home, env):
    # Include interpreter startup. The same 32 hosts and 32 other windows
    # are used on every pass, without querying the user's processes.
    for pid in range(100, 196):
        path = home / "proc" / str(pid)
        path.mkdir(parents=True)
        name = "ghostty" if pid < 132 else "firefox" if pid < 164 else "codex"
        (path / "comm").write_text(name + "\n")
        if pid < 132:
            task = path / "task" / str(pid)
            task.mkdir(parents=True)
            (task / "children").write_text(str(pid + 64))
        if pid >= 164:
            (path / "cmdline").write_bytes(b"codex\0")
    code = ("import sys; sys.path.insert(0,sys.argv[1]); import agents; "
            "agents.PROC='proc'; agents.main([str(i) for i in range(100,164)])")
    samples = []
    for _ in range(7):
        start = time.monotonic()
        result = subprocess.check_output(["/usr/bin/python3", "-BIS", "-c", code, root / "scripts"],
                                         cwd=home, env=env, timeout=5)
        samples.append((time.monotonic() - start) * 1000)
        if json.loads(result)["procs"] != {str(i): "codex" for i in range(100, 132)}:
            raise ValueError("agent scan did not identify all 32 synthetic terminals")
    return statistics.median(samples)


def measure(root, batches):
    with tempfile.TemporaryDirectory(prefix="sd-bench-", dir="/tmp") as tmp:
        home = Path(tmp)
        env = fixture(root, home)
        scan = agent_scan(root, home, env)
        wayland = dict(env, WLR_BACKENDS="headless", WLR_RENDERER="pixman",
                       WLR_HEADLESS_OUTPUTS="1", WLR_LIBINPUT_NO_DEVICES="1")
        with process(["/usr/bin/sway", "-c", "sway.conf"], home, wayland) as sway:
            for _ in range(150):
                socket = next((p for p in home.glob("wayland-*") if p.is_socket()), None)
                if socket:
                    break
                if sway.poll() is not None:
                    raise ValueError(sway.stdout.read())
                time.sleep(.02)
            else:
                raise ValueError("private Sway did not start")
            env.update(SD_BATCHES=str(batches), WAYLAND_DISPLAY=socket.name, QT_QPA_PLATFORM="wayland",
                       QT_QUICK_BACKEND="software", QS_DISABLE_FILE_WATCHER="1")
            with process(["/usr/bin/quickshell", "--no-color", "-p", tmp], home, env) as shell:
                marks, times, log = [], [], []
                for line in shell.stdout:
                    log.append(line)
                    if "SD_BENCH " in line:
                        marker = line.split("SD_BENCH ")[1].strip()
                        if marker.startswith("open "):
                            latency = int(marker.split()[1])
                            if latency < 0:
                                raise ValueError("clock changed during measurement")
                            times.append(latency)
                        else:
                            marks.append((marker, sample(shell.pid)))
                    if re.search(r"(?:WARN|ERROR).*\.qml[: ]|(?:Type|Reference|Syntax)Error:|Binding loop|ERROR:", line):
                        raise ValueError("".join(log))
                expected = ["idle", "ready"] + ["settled"] * batches
                if shell.wait() or [name for name, _ in marks] != expected or len(times) != batches * 10:
                    raise ValueError("incomplete scenario\n" + "".join(log))
                return metrics([m[1] for m in marks], times, scan)


def metrics(marks, times, scan):
    idle, ready, first, *rest = marks
    end = rest[-1]
    result = dict(
        startup_cpu_ms=idle["ticks"] * 1000 / TICKS,
        idle_core_pct=100 * (ready["ticks"] - idle["ticks"]) / TICKS / (ready["time"] - idle["time"]),
        idle_pss_mib=ready["pss"], idle_private_mib=ready["private"],
        open_p50_ms=statistics.median(times), open_p95_ms=sorted(times)[math.ceil(.95 * len(times)) - 1],
        cpu_ms_per_open=(end["ticks"] - ready["ticks"]) * 1000 / TICKS / len(times),
        settled_pss_mib=end["pss"], settled_private_mib=end["private"],
        warm_growth_mib=end["private"] - first["private"],
        fd_growth=end["fds"] - ready["fds"], helpers=end["helpers"], agent_scan_ms=scan)
    return {key: round(value, 3) for key, value in result.items()} | {
        "batch_private_mib": [round(m["private"], 3) for m in marks[2:]]}


def source(root):
    digest = hashlib.sha256()
    lines = 0
    for pattern in ("*.qml", "*.js", "scripts/*", "hooks/*"):
        for path in sorted(root.glob(pattern)):
            if path.is_file():
                data = path.read_bytes()
                digest.update(str(path.relative_to(root)).encode() + b"\0" + data + b"\0")
                lines += len(data.splitlines())
    return dict(sha256=digest.hexdigest(), lines=lines)


def machine():
    cpu = next((line.split(":", 1)[1].strip() for line in Path("/proc/cpuinfo").read_text().splitlines()
                if line.startswith("model name")), os.uname().machine)
    packages = ["quickshell", "qt6-base", "qt6-declarative", "sway", "omarchy", "python"]
    versions = subprocess.check_output(["pacman", "-Q", *packages], text=True)
    return dict(cpu=cpu, ticks=TICKS, packages=versions.splitlines())


def run(root, runs, batches):
    if not Path("/usr/bin/inotifywait").is_file():
        raise ValueError("inotifywait is required")
    if not (root / "Spacedock.qml").is_file() or not COMMONS.is_dir():
        raise ValueError("requires a Spacedock plugin tree and installed Omarchy Commons")
    report = dict(scenario=1, batches=batches, source=source(root), machine=machine(), runs=[])
    for i in range(runs):
        print(f"Running session {i + 1}/{runs}", file=sys.stderr)
        signal.alarm(40 + 15 * batches)
        try:
            report["runs"].append(measure(root, batches))
        finally:
            signal.alarm(0)
    if source(root) != report["source"]:
        raise ValueError("source changed during measurement")
    print(json.dumps(report, indent=2))


def timeout(*_):
    raise TimeoutError("scenario timed out waiting for the dock")


def compare(before, after, check):
    a, b = [json.loads(path.read_text()) for path in (before, after)]
    if a["scenario"] != 1 or b["scenario"] != 1 or a["batches"] != b["batches"] or a["batches"] < 2:
        raise ValueError("use the same scenario version and batch count")
    if a["machine"] != b["machine"]:
        if check:
            raise ValueError("--check requires matching hardware and package metadata")
        print("Different machines or packages. Compare with caution.", file=sys.stderr)
    count = min(len(a["runs"]), len(b["runs"]))
    if not count or (check and count < 3):
        raise ValueError("need at least one session per report, three with --check")
    keys = ("startup_cpu_ms idle_core_pct idle_pss_mib idle_private_mib open_p50_ms open_p95_ms "
            "cpu_ms_per_open settled_pss_mib settled_private_mib warm_growth_mib fd_growth helpers "
            "agent_scan_ms").split()
    for label, report in zip("AB", (a, b)):
        for row in report["runs"]:
            if (row.keys() != set(keys) | {"batch_private_mib"}
                    or len(row["batch_private_mib"]) != report["batches"]
                    or not all(math.isfinite(v) for v in row["batch_private_mib"])):
                raise ValueError("inconsistent scenario results")
        code = report["source"]
        print(f"{label}  {code['sha256'][:12]}  {code['lines']} lines  {len(report['runs'])} sessions")
    print(f"{'metric':22} {'median A':>10} {'median B':>10} {'B - A':>10}  ranges")
    higher = False
    for name in keys:
        left, right = [[row[name] for row in r["runs"]] for r in (a, b)]
        if not all(math.isfinite(v) for v in left + right):
            raise ValueError(f"invalid {name}")
        x, y = statistics.median(left), statistics.median(right)
        trend = ""
        if count >= 3:
            if min(right) > max(left):
                higher = True
                trend = "higher"
            elif max(right) < min(left):
                trend = "lower"
        print(f"{name:22} {x:10.3f} {y:10.3f} {y - x:+10.3f}  {trend}".rstrip())
    return int(check and higher)


def cache(root):
    # A separate Qt process keeps rendering, Sway and real desktop entries
    # out of this intentionally high-churn workload.
    with tempfile.TemporaryDirectory(prefix="sd-cache-", dir="/tmp") as tmp:
        home = Path(tmp)
        shutil.copyfile(root / "AppResolver.js", home / "AppResolver.js")
        shutil.copyfile(HERE / "cache.qml", home / "shell.qml")
        env = dict(LANG="C.UTF-8", HOME=tmp, TMPDIR=tmp, XDG_RUNTIME_DIR=tmp, PATH="/usr/bin",
                   QS_DISABLE_FILE_WATCHER="1", QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software",
                   DBUS_SESSION_BUS_ADDRESS="unix:path=" + tmp + "/no-bus")
        rows, log = [], []
        signal.alarm(20)
        with process(["/usr/bin/quickshell", "--no-color", "-p", tmp], home, env) as shell:
            for line in shell.stdout:
                log.append(line)
                if "ERROR" in line or "WARN scene" in line:
                    raise ValueError(line)
                if "SD_CACHE " in line:
                    mark = sample(shell.pid)
                    if not rows:
                        start = mark["ticks"]
                    rows.append(dict(classes=int(line.split()[-1]), private_mib=round(mark["private"], 3),
                                     cpu_ms=(mark["ticks"] - start) * 1000 / TICKS))
            if shell.wait() or [r["classes"] for r in rows] != list(range(0, 50001, 10000)):
                raise ValueError("incomplete cache probe\n" + "".join(log))
        signal.alarm(0)
        print(json.dumps(dict(scenario="cache-v1", source=source(home), machine=machine(), samples=rows), indent=2))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(dest="mode", required=True)
    measure_mode = modes.add_parser("run", help="write a JSON report to stdout")
    measure_mode.add_argument("--root", type=Path, default=HERE.parents[1], help="plugin directory")
    measure_mode.add_argument("--runs", type=int, default=5, help="fresh sessions (default 5)")
    measure_mode.add_argument("--batches", type=int, default=2, help="groups of ten opens per session (minimum 2)")
    cache_mode = modes.add_parser("cache", help="stress the window class cache in an offscreen Qt process")
    cache_mode.add_argument("--root", type=Path, default=HERE.parents[1], help="plugin directory")
    diff = modes.add_parser("compare", help="compare two reports, defaulting to the recorded baseline")
    diff.add_argument("before", type=Path, nargs="?", default=HERE / "baseline.json")
    diff.add_argument("after", type=Path)
    diff.add_argument("--check", action="store_true", help="exit 1 for consistently higher measurements")
    args = parser.parse_args()
    try:
        if args.mode == "compare":
            return compare(args.before, args.after, args.check)
        signal.signal(signal.SIGALRM, timeout)
        if args.mode == "cache":
            return cache(args.root.resolve())
        if args.runs < 1 or args.batches < 2:
            parser.error("need at least one run and two batches")
        run(args.root.resolve(), args.runs, args.batches)
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    sys.exit(main())
