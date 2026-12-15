#!/usr/bin/env python3
"""Sample one Linux process passively. Runs emit one JSON object per interval."""

import argparse
import json
import math
import os
from pathlib import Path
import statistics
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

METRICS = ("cpu_pct", "child_cpu_pct", "rss_mib", "pss_mib", "vram_mib", "fds", "threads")
TICKS = os.sysconf("SC_CLK_TCK")


def shell_pid():
    matches = []
    for proc in Path("/proc").glob("[0-9]*"):
        try:
            if proc.stat().st_uid != os.getuid():
                continue
            if (proc / "comm").read_bytes().strip() not in (b"quickshell", b"qs"):
                continue
            args = (proc / "cmdline").read_bytes().split(b"\0")
        except OSError:
            continue
        paths = [path for flag, path in zip(args, args[1:]) if flag in (b"-p", b"--path")]
        paths.extend(arg[7:] for arg in args if arg.startswith(b"--path="))
        if any(path.rstrip(b"/") == b"/usr/share/omarchy/shell" for path in paths):
            matches.append(int(proc.name))
    if len(matches) != 1:
        raise ValueError(f"found {len(matches)} Omarchy shells, select one with --pid")
    return matches[0]


def counters(proc):
    # The command name in parentheses may itself contain spaces and ')'.
    fields = (proc / "stat").read_bytes().rsplit(b")", 1)[1].split()
    if fields[0] in (b"Z", b"X"):
        raise ValueError("the process exited")
    # cutime and cstime include short-lived helpers even between two samples.
    own = int(fields[11]) + int(fields[12])
    waited = int(fields[13]) + int(fields[14])
    return int(fields[19]), own, waited, time.monotonic()


def nvidia_mib(xml, pid):
    values = []
    for process in ET.fromstring(xml).iter("process_info"):
        if process.findtext("pid") == str(pid):
            value = (process.findtext("used_memory") or "").split()
            if len(value) == 2 and value[1] == "MiB" and value[0].isdigit():
                values.append(int(value[0]))
    return sum(values) if values else None


def vram(proc, fds):
    # Duplicated descriptors can share one DRM client and its memory counters.
    clients = {}
    nvidia = False
    for fd in fds:
        try:
            device = os.readlink(fd)
            if device.startswith("/dev/nvidia"):
                nvidia = True
            if not device.startswith("/dev/dri/"):
                continue
            lines = (proc / "fdinfo" / fd.name).read_text().splitlines()
            info = dict(line.split(":", 1) for line in lines if ":" in line)
        except OSError:  # Descriptor closed between samples.
            continue
        memory = info.get("drm-memory-vram", "").split()
        if "drm-client-id" in info and len(memory) == 2 and memory[0].isdigit():
            scale = {"B": 1024**2, "KiB": 1024, "MiB": 1}.get(memory[1])
            if scale:
                key = (info.get("drm-pdev", device), info["drm-client-id"])
                clients[key] = int(memory[0]) / scale
    if clients:
        return sum(clients.values()), "drm"
    if nvidia:
        try:
            xml = subprocess.check_output(["nvidia-smi", "-q", "-x"], stderr=subprocess.DEVNULL, timeout=4)
            value = nvidia_mib(xml, proc.name)
            if value is not None:
                return value, "nvidia-smi"
        except (OSError, subprocess.SubprocessError, ET.ParseError):
            pass
    return None, None


def snapshot(proc):
    status = (proc / "status").read_text(errors="replace")
    try:
        status += (proc / "smaps_rollup").read_text()
    except (PermissionError, FileNotFoundError):
        pass
    fields = {line.split(":")[0]: line.split()[1] for line in status.splitlines()
              if line.startswith(("VmRSS:", "Rss:", "Pss:", "Threads:"))}
    fds = list((proc / "fd").iterdir())
    memory, source = vram(proc, fds)
    return dict(rss_mib=round(int(fields.get("Rss") or fields["VmRSS"]) / 1024, 3),
                pss_mib=round(int(fields["Pss"]) / 1024, 3) if "Pss" in fields else None,
                vram_mib=memory, vram_source=source, fds=len(fds), threads=int(fields["Threads"]))


def measure(pid, samples, interval):
    proc = Path("/proc") / str(pid)
    start, ticks, children, before = counters(proc)
    origin = before
    for _ in range(samples):
        time.sleep(max(0, before + interval - time.monotonic()))
        identity, total, waited, now = counters(proc)
        row = snapshot(proc)
        if identity != start or counters(proc)[0] != start:
            raise ValueError("PID reused, stopping this run")
        scale = 100 / TICKS / (now - before)
        row.update(pid=pid, start_ticks=start, elapsed_s=now - origin,
                   cpu_s=(total - ticks) / TICKS, child_cpu_s=(waited - children) / TICKS,
                   cpu_pct=round((total - ticks) * scale, 3),
                   child_cpu_pct=round((waited - children) * scale, 3))
        print(json.dumps(row), flush=True)
        before, ticks, children = now, total, waited


def read_run(path):
    with open(path) as stream:
        rows = [json.loads(line) for line in stream if line.strip()]
    if not rows or len({(r["pid"], r["start_ticks"]) for r in rows}) != 1:
        raise ValueError(f"{path} must contain samples from one process")
    return rows


def summary(rows, key):
    values = [row[key] for row in rows if row.get(key) is not None]
    if not values:
        return None, None
    return statistics.median(values), values[-1] - values[0] if len(values) > 1 else None


def cpu_usage(rows, prefix):
    """Include bursts between idle samples, even with uneven intervals."""
    previous = seconds = 0
    for row in rows:
        end = row["elapsed_s"]
        if not math.isfinite(end) or end <= previous:
            raise ValueError("elapsed_s must increase from zero")
        # Older reports only store the rounded percentage for each interval.
        used = row.get(prefix + "_s")
        if used is None:
            pct = row.get(prefix + "_pct")
            if pct is None:
                return None, None
            used = pct * (end - previous) / 100
        seconds += used
        previous = end
    return seconds, 100 * seconds / previous


def print_metric(key, left, right, *extra):
    delta = right - left if left is not None and right is not None else None
    values = (left, right, delta, *extra)
    print(f"{key:14}", " ".join(f"{v:11.3f}" if v is not None else f"{'n/a':>11}" for v in values))


def compare(first, second):
    a, b = read_run(first), read_run(second)
    print(f"A: {len(a)} samples over {a[-1]['elapsed_s']:.4f} s, B: {len(b)} samples over {b[-1]['elapsed_s']:.4f} s")
    print(f"{'metric':14} {'median A':>11} {'median B':>11} {'B - A':>11} {'drift A':>11} {'drift B':>11}")
    for key in METRICS:
        left, drift_a = summary(a, key)
        right, drift_b = summary(b, key)
        print_metric(key, left, right, drift_a, drift_b)
    print(f"\n{'whole run':14} {'A':>11} {'B':>11} {'B - A':>11}")
    for prefix in ("cpu", "child_cpu"):
        seconds_a, mean_a = cpu_usage(a, prefix)
        seconds_b, mean_b = cpu_usage(b, prefix)
        print_metric(prefix + "_s", seconds_a, seconds_b)
        print_metric(prefix + "_avg%", mean_a, mean_b)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(dest="mode", required=True)
    for name, count, seconds in [("run", 10, 1), ("soak", 120, 60)]:
        mode = modes.add_parser(name, help=f"{count} samples every {seconds} s by default")
        mode.add_argument("--pid", type=int, help="target PID (default: current user's Omarchy shell)")
        mode.add_argument("--samples", type=int, default=count)
        mode.add_argument("--interval", type=float, default=seconds, help="seconds per sample")
    diff = modes.add_parser("compare", help="compare two JSONL runs")
    diff.add_argument("first")
    diff.add_argument("second")
    args = parser.parse_args()
    try:
        if args.mode == "compare":
            return compare(args.first, args.second)
        if args.pid is not None and args.pid < 1:
            parser.error("--pid must be a positive number")
        if args.samples < 1 or not math.isfinite(args.interval) or args.interval <= 0:
            parser.error("--samples and --interval must be positive and finite")
        measure(shell_pid() if args.pid is None else args.pid, args.samples, args.interval)
    except (OSError, ValueError, KeyError, TypeError, OverflowError) as error:
        parser.error(str(error))
    except KeyboardInterrupt:
        sys.exit(130)


if __name__ == "__main__":
    main()
