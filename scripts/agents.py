#!/usr/bin/env python3
"""Read the dock's agent data as JSON.

    agents.py [--t3] [--status-only|--icons-only] <window pid>... [--skip <pid>...]
    agents.py --t3-only

  procs     { pid: agent id } one logo per unambiguous window
  herdr     { pid: session } windows showing a herdr session
  sessions  { session: [agent, ...] } compact menu and status data
  t3        T3 Code's recent threads (with --t3 or --t3-only), or null

Skipped windows (shared PIDs and T3 Code) still bound another window's
subtree. Process arguments stay local to the scanner.
"""

import json
import os
import re
import sys
import time

PROC = "/proc"
PROCS_PER_WINDOW = 256
TASKS_PER_WINDOW = 512
MAX_WINDOWS = 128
MAX_DEPTH = 10
MAX_SESSIONS = 16
SNAPSHOT_CAP = 2 * 1024 * 1024
MENU_ROWS = 8
SESSION_NAME = re.compile(r"[A-Za-z0-9._-]{1,64}")

AGENT_IDS = frozenset((
    "claude", "codex", "grok", "opencode", "agy", "copilot", "crush",
    "cursor-agent", "hermes", "muse", "omp", "ori", "pi", "kimi", "qwen",
    "dsh", "mcode", "freebuff", "kilo", "devin", "amp", "openclaw",
))
INTERPRETER = re.compile(r"node(js)?|bun|deno|python(3(\.\d+)?)?")


def read(path, limit):
    try:
        with open(path, "rb", buffering=0) as f:
            return f.read(limit)
    except OSError:
        return b""


# Check the host, not the window class. Terminals set custom classes for
# TUI apps, and editors can host a terminal too. Linux truncates comm to
# 15 bytes. Hook reports still work for other hosts without a subtree scan.
HOSTS = frozenset(name[:15] for name in (
    "ghostty", "kitty", "alacritty", "foot", "footclient", "wezterm", "wezterm-gui",
    "konsole", "gnome-terminal-server", "gnome-terminal", "kgx", "xfce4-terminal",
    "tilix", "xterm", "st", "uxterm", "urxvt", "rio", "cosmic-term", "ptyxis",
    "terminator", "terminology", "contour", "warp-terminal", "tabby", "qterminal",
    "code", "code-oss", "codium", "cursor", "zed", "zed-editor", "antigravity",
))


def scan_window(window, boundaries, want_logo):
    """Walk only this window's subtree. Worker threads can spawn children too."""
    comm = read(f"{PROC}/{window}/comm", 64).strip().decode(errors="replace").lower()
    if comm not in HOSTS:
        return None, None
    logo = session = None
    seen = {window}
    queue = [(window, 0)]
    budget = TASKS_PER_WINDOW
    # Appending to the list walks it breadth first, favouring the nearest agent.
    for pid, depth in queue:
        if pid != window:
            boundary = identify(pid)
            if boundary is not None:
                agent, client = boundary
                if want_logo and agent and not logo:
                    logo = agent
                session = session or client
                if session and (logo or not want_logo):
                    break
                # The agent's tools and herdr's server are not other terminals.
                continue
        if not budget or depth >= MAX_DEPTH:
            continue
        try:
            with os.scandir(f"{PROC}/{pid}/task") as tasks:
                for task in tasks:
                    if not budget:
                        break
                    budget -= 1
                    raw = read(f"{task.path}/children", 4096)
                    for token in raw.split():
                        if not token.isdigit() or len(token) > 10:
                            continue
                        child = int(token)
                        if child <= 1 or child in boundaries or child in seen:
                            continue
                        seen.add(child)
                        queue.append((child, depth + 1))
                        if len(queue) > PROCS_PER_WINDOW:
                            budget = 0
                            break
        except OSError:
            pass  # The process exited or its tasks are inaccessible.
    return logo, session


def herdr_session(argv):
    """The session a local herdr client shows, excluding server and API calls."""
    if not argv or os.path.basename(argv[0]) != "herdr":
        return None
    if len(argv) == 4 and argv[1:3] == ["session", "attach"]:
        argv = [argv[0], "--session", argv[3]]
    session = None
    args = iter(argv[1:])
    for arg in args:
        if arg == "--handoff":
            continue
        if session is not None:
            return None
        if arg == "--session":
            session = next(args, "")
        elif arg.startswith("--session="):
            session = arg.split("=", 1)[1]
        else:
            return None
    if session is None:
        return "default"
    return session if SESSION_NAME.fullmatch(session) and not session.startswith("-") else None


def identify(pid):
    """Return a scan boundary even when icons are off or already resolved."""
    comm = read(f"{PROC}/{pid}/comm", 64).removesuffix(b"\n").decode(errors="replace")
    if comm in AGENT_IDS:
        return comm, None
    # Scripts use the interpreter's name. Some runtimes rename their main
    # thread, and packaged agents can have versioned native executable names.
    if comm != "herdr" and not (
        INTERPRETER.fullmatch(comm) or comm == "MainThread"
        or comm.partition("-")[0] in AGENT_IDS or re.match(r"v?\d+\.", comm)
    ):
        return None
    raw = read(f"{PROC}/{pid}/cmdline", 4097)
    if comm == "herdr":
        if len(raw) > 4096 or not raw.endswith(b"\0"):
            return None, None
        return None, herdr_session(raw[:-1].decode(errors="replace").split("\0"))
    # Ignore any incomplete argument at the read boundary.
    argv = raw.split(b"\0", 2)[:-1]
    names = [os.path.basename(a).decode(errors="replace") for a in argv]
    if names and names[0] in AGENT_IDS:
        return names[0], None
    if len(names) == 2 and (INTERPRETER.fullmatch(comm) or INTERPRETER.fullmatch(names[0])):
        if names[1] in AGENT_IDS:
            return names[1], None
    return None


def read_snapshot(cmd, deadline):
    """Limit bytes during capture, even for an oversized or stalled server."""
    import select
    import subprocess
    data = bytearray()
    with subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as proc:
        try:
            while len(data) <= SNAPSHOT_CAP:
                left = deadline - time.monotonic()
                if left <= 0 or not select.select([proc.stdout], [], [], left)[0]:
                    return None
                chunk = os.read(proc.stdout.fileno(), min(65536, SNAPSHOT_CAP + 1 - len(data)))
                if not chunk:
                    return data if proc.wait(timeout=max(0, deadline - time.monotonic())) == 0 else None
                data.extend(chunk)
        finally:
            if proc.poll() is None:
                proc.kill()
    return None


def snapshot(session, deadline, want_rows):
    import subprocess
    cmd = ["herdr"] + ([] if session == "default" else ["--session", session]) + ["api", "snapshot"]
    try:
        raw = read_snapshot(cmd, deadline)
        agents = json.loads(raw)["result"]["snapshot"]["agents"]
    except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError, RecursionError):
        return []
    if not isinstance(agents, list):
        return []
    result = []
    for a in agents[:64]:
        if not isinstance(a, dict):
            continue
        name = a.get("agent")
        if not isinstance(name, str) or not SESSION_NAME.fullmatch(name):
            continue
        status = a.get("agent_status")
        row = {"agent": name, "agent_status": status if status in ("working", "blocked", "done") else ""}
        # Rows beyond the menu still contribute to the strongest status.
        if want_rows and len(result) < MENU_ROWS:
            title, cwd, pane = a.get("terminal_title_stripped"), a.get("cwd"), a.get("pane_id")
            if not isinstance(title, str) or not title:
                title = os.path.basename(cwd) if isinstance(cwd, str) else ""
            row["title"] = title[:128]
            row["pane_id"] = pane if isinstance(pane, str) and re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9:._-]{0,63}", pane) else ""
        result.append(row)
    return result


# T3 Code's latest run per thread, its pending questions and approvals, and
# when it was last opened. Compute badges over all top-level threads before
# limiting menu data. Materialize once to avoid repeating the correlated reads.
# shortcut: reads T3 Code's own database schema (statev2), which may change
# in an update; switch to a `t3 thread list` across projects if T3 grows one.
T3_QUERY = """
WITH threads AS MATERIALIZED (
SELECT substr(t.title, 1, 128) AS title, substr(r.status, 1, 32) AS run,
  max(t.updated_at, coalesce(r.completed_at, '')) AS recent,
  substr(r.completed_at, 1, 64) AS completedAt,
  EXISTS(SELECT 1 FROM orchestration_v2_projection_runtime_requests q
    WHERE q.thread_id = t.thread_id AND q.status = 'pending' AND q.kind <> 'auth_refresh') AS pending,
  substr(json_extract(t.payload_json, '$.lastVisitedAt'), 1, 64) AS lastVisitedAt,
  substr(json_extract(t.payload_json, '$.settledAt'), 1, 64) AS settledAt
FROM orchestration_v2_projection_threads t
LEFT JOIN orchestration_v2_projection_runs r ON r.run_id = (
  SELECT run_id FROM orchestration_v2_projection_runs WHERE thread_id = t.thread_id ORDER BY ordinal DESC LIMIT 1)
WHERE t.deleted_at IS NULL AND t.archived_at IS NULL
  AND json_extract(t.payload_json, '$.lineage.parentThreadId') IS NULL
), states AS (
  SELECT *, CASE
    WHEN pending OR run = 'waiting' THEN 3
    WHEN run IN ('queued', 'preparing', 'starting', 'running') THEN 2
    WHEN coalesce(settledAt, '') <> '' OR coalesce(completedAt, '') <= coalesce(lastVisitedAt, '') THEN 0
    WHEN run = 'failed' THEN 3
    WHEN run = 'completed' THEN 1
    ELSE 0 END AS priority
  FROM threads
)
SELECT title, run, pending, completedAt, lastVisitedAt, settledAt,
  max(priority) OVER () AS strongest, sum(priority = 2) OVER () AS workingCount
FROM states
ORDER BY (priority = 3) DESC, (priority = 2) DESC, recent DESC
LIMIT 12
"""


def t3_threads():
    home = os.environ.get("T3CODE_HOME") or os.path.expanduser("~/.t3")
    path = os.path.join(home, "userdata", "statev2.sqlite")
    if not os.path.exists(path):
        return None
    import sqlite3
    from pathlib import Path
    try:
        db = sqlite3.connect(Path(path).absolute().as_uri() + "?mode=ro", uri=True, timeout=1)
        try:
            deadline = time.monotonic() + 1
            db.set_progress_handler(lambda: time.monotonic() >= deadline, 10000)
            db.row_factory = sqlite3.Row
            return [dict(row) for row in db.execute(T3_QUERY)]
        finally:
            db.close()
    except sqlite3.Error:
        return None


def scan(args):
    roots, skip = set(), set()
    target = roots
    for arg in args:
        if arg == "--skip":
            target = skip
        elif arg.isdecimal() and len(arg) <= 10 and int(arg) > 1:
            target.add(int(arg))
    procs, herdr, sessions = {}, {}, {}
    boundaries = roots | skip
    want_logo = "--status-only" not in args
    want_rows = "--icons-only" not in args
    for window in sorted(roots - skip)[:MAX_WINDOWS]:
        agent, session = scan_window(window, boundaries, want_logo)
        if agent:
            procs[window] = agent
        if session:
            herdr[window] = session
    deadline = time.monotonic() + 2
    clients = list(dict.fromkeys(herdr.values()))[:MAX_SESSIONS]
    for i, session in enumerate(clients):
        now = time.monotonic()
        if now >= deadline:
            break
        # Reserve a share for every remaining client, reclaiming unused time.
        share = (deadline - now) / (len(clients) - i)
        sessions[session] = snapshot(session, now + share, want_rows)
    return {"procs": procs, "herdr": herdr, "sessions": sessions, "t3": t3_threads() if "--t3" in args else None}


def main(args):
    result = t3_threads() if "--t3-only" in args else scan(args)
    json.dump(result, sys.stdout, separators=(",", ":"))


if __name__ == "__main__":
    main(sys.argv[1:])
