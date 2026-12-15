#!/usr/bin/env python3
"""Read the dock's agent data as JSON.

    agents.py [--t3] [--status-only|--icons-only] [--after=PID] <window pid>... [--skip <pid>...]
    agents.py --t3-only [--thread=JSON_ID]
    agents.py --status-only --pane=ID <window pid> [--skip <pid>...]

  procs     { pid: agent id } one logo per unambiguous window
  herdr     { pid: session } windows showing a herdr session
  sessions  { session: [agent, ...] } compact menu and status data
  trees     { pid: { children, boundaries } } dependencies of positive matches
  deferred  eligible window PIDs left for a later scan
  deferredSessions  sessions still awaiting a full turn under the scan limits
  after     resume after this PID to rotate both window and session limits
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
AGENT_PREFIXES = tuple(name + "-" for name in AGENT_IDS)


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


def is_host(window):
    comm = read(f"{PROC}/{window}/comm", 64).strip().decode(errors="replace").lower()
    return comm in HOSTS


def scan_window(window, boundaries, want_logo):
    """Walk only this window's subtree. Worker threads can spawn children too."""
    logo = session = None
    seen = {window}
    stopped = set()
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
                        if child <= 1 or child in seen:
                            continue
                        if child in boundaries:
                            stopped.add(child)
                            continue
                        seen.add(child)
                        queue.append((child, depth + 1))
                        if len(queue) > PROCS_PER_WINDOW:
                            budget = 0
                            break
        except OSError:
            pass  # The process exited or its tasks are inaccessible.
    return logo, session, {"children": sorted(seen - {window}), "boundaries": sorted(stopped)}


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
        or comm.startswith(AGENT_PREFIXES) or re.match(r"v?\d+\.", comm)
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


def snapshot(session, deadline, want_rows, pane_id=None):
    import subprocess
    cmd = ["herdr"] + ([] if session == "default" else ["--session", session]) + ["api", "snapshot"]
    try:
        raw = read_snapshot(cmd, deadline)
        agents = json.loads(raw)["result"]["snapshot"]["agents"]
    except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError, RecursionError):
        return None
    if not isinstance(agents, list):
        return None
    # Keep the most important panes, even if an idle group fills the menu.
    # Equal ranks retain the server's pane order.
    ranks = {"blocked": 3, "working": 2, "done": 1}
    valid = [a for a in agents if isinstance(a, dict) and isinstance(a.get("agent"), str)
             and SESSION_NAME.fullmatch(a["agent"])
             and (pane_id is None or a.get("pane_id") == pane_id)]
    if len(valid) > MENU_ROWS:
        valid.sort(key=lambda a: ranks.get(str(a.get("agent_status")), 0), reverse=True)
    result = []
    for a in valid[:MENU_ROWS]:
        name = a["agent"]
        status = a.get("agent_status")
        row = {"agent": name, "agent_status": status if status in ("working", "blocked", "done") else ""}
        if want_rows:
            title, cwd, pane = a.get("terminal_title_stripped"), a.get("cwd"), a.get("pane_id")
            if not isinstance(title, str) or not title:
                title = os.path.basename(cwd) if isinstance(cwd, str) else ""
            row["title"] = title[:128]
            row["pane_id"] = pane if isinstance(pane, str) and re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9:._-]{0,63}", pane) else ""
        result.append(row)
    return result


# T3 Code's latest run per thread, its pending questions and approvals, and
# when it was last opened. Compute badges over all top-level threads before
# limiting menu data. Read requests and runs once even on unindexed databases.
# SQLite takes the other columns from the row with the single max(ordinal).
# shortcut: reads T3 Code's own database schema (statev2), which may change
# in an update; switch to a `t3 thread list` across projects if T3 grows one.
T3_VISIBLE = """
WHERE t.deleted_at IS NULL AND t.archived_at IS NULL
  AND json_extract(t.payload_json, '$.lineage.parentThreadId') IS NULL
"""
T3_TARGET = """
SELECT t.thread_id AS id FROM orchestration_v2_projection_threads t
""" + T3_VISIBLE + " AND t.thread_id = json_extract(?, '$') LIMIT 1"
T3_QUERY = """
WITH latest AS (
  SELECT thread_id, status, completed_at, max(ordinal)
  FROM orchestration_v2_projection_runs GROUP BY thread_id
), threads AS MATERIALIZED (
SELECT t.thread_id AS id, substr(t.title, 1, 128) AS title, substr(r.status, 1, 32) AS run,
  max(t.updated_at, coalesce(r.completed_at, '')) AS recent,
  substr(r.completed_at, 1, 64) AS completedAt,
  t.thread_id IN (SELECT thread_id FROM orchestration_v2_projection_runtime_requests
    WHERE status = 'pending' AND kind <> 'auth_refresh' AND thread_id IS NOT NULL) AS pending,
  substr(json_extract(t.payload_json, '$.lastVisitedAt'), 1, 64) AS lastVisitedAt,
  substr(json_extract(t.payload_json, '$.settledAt'), 1, 64) AS settledAt
FROM orchestration_v2_projection_threads t
LEFT JOIN latest r ON r.thread_id = t.thread_id
""" + T3_VISIBLE + """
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
SELECT id, title, run, pending, completedAt, lastVisitedAt, settledAt,
  max(priority) OVER () AS strongest, sum(priority = 2) OVER () AS workingCount
FROM states
ORDER BY (pending OR coalesce(run, '') = 'waiting') DESC, priority DESC, recent DESC
LIMIT 12
"""


def t3_threads(thread_id=None):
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
            if thread_id is not None:
                return [dict(row) for row in db.execute(T3_TARGET, (thread_id,))]
            return [dict(row) for row in db.execute(T3_QUERY)]
        finally:
            db.close()
    except sqlite3.Error:
        return None


def session_snapshots(clients, want_rows, pane_id=None, rotating=False):
    """Reserve time for every client, then share any surplus among timeouts."""
    deadline = time.monotonic() + 2
    sessions = {}
    # On a rotation, give the other clients up to half the budget first.
    # The chosen client gets one uninterrupted turn with all remaining time,
    # including any savings from quick replies, even if it needs over a second.
    if rotating:
        clients = clients[1:] + clients[:1]
    for attempt in range(2):
        slow = []
        for i, session in enumerate(clients):
            now = time.monotonic()
            if now >= deadline:
                return sessions, slow + clients[i:], clients[i:] if not attempt else []
            share = (deadline - now) / (len(clients) - i)
            if not attempt and rotating and i < len(clients) - 1:
                share = min(share, 1 / (len(clients) - 1))
            elif not attempt and not i:
                share = max(share, 0.5)
            until = min(deadline, now + share)
            rows = snapshot(session, until, want_rows, pane_id)
            if rows is not None:
                sessions[session] = rows
            elif time.monotonic() >= until:
                slow.append(session)
        clients = slow
    return sessions, slow, []


def scan(args):
    roots, skip = set(), set()
    target = roots
    after = 0
    pane_id = None
    for arg in args:
        if arg == "--skip":
            target = skip
        elif arg.startswith("--after=") and arg[8:].isdecimal() and len(arg[8:]) <= 10:
            after = int(arg[8:])
        elif arg.startswith("--pane="):
            pane_id = arg[7:]
        elif arg.isdecimal() and len(arg) <= 10 and int(arg) > 1:
            target.add(int(arg))
    procs, herdr, trees = {}, {}, {}
    boundaries = roots | skip
    want_logo = "--status-only" not in args
    want_rows = "--icons-only" not in args
    hosts = [pid for pid in sorted(roots - skip, key=lambda p: (p <= after, p)) if is_host(pid)]
    windows = hosts[:MAX_WINDOWS]
    resume = windows[-1] if len(hosts) > len(windows) else after
    clients = {}
    for i, window in enumerate(windows):
        agent, session, tree = scan_window(window, boundaries, want_logo)
        if agent or session:
            trees[window] = tree
        if agent:
            procs[window] = agent
        if session:
            herdr[window] = session
            clients.setdefault(session, windows[i - 1])
    names = list(clients)
    priority = names[0] if after and names else None
    sessions, slow, untried = session_snapshots(names[:MAX_SESSIONS], want_rows, pane_id, bool(priority))
    # Move the long turn past a permanently unresponsive client. A timeout
    # on a short slice alone is not evidence that a session went offline.
    deferred = [name for name in slow if name != priority] + names[MAX_SESSIONS:]
    if deferred:
        resume = clients[deferred[0]]
    if priority in untried:
        deferred.append(priority)
    return {"procs": procs, "herdr": herdr, "sessions": sessions, "trees": trees,
            "deferredSessions": deferred,
            "deferred": hosts[MAX_WINDOWS:], "after": resume, "t3": t3_threads() if "--t3" in args else None}


def main(args):
    thread_id = next((arg[9:] for arg in args if arg.startswith("--thread=")), None)
    result = t3_threads(thread_id) if "--t3-only" in args else scan(args)
    json.dump(result, sys.stdout, separators=(",", ":"))


if __name__ == "__main__":
    # Let read_snapshot's finally block reap a pending client on suspend.
    import signal
    signal.signal(signal.SIGTERM, lambda signum, frame: sys.exit(128 + signum))
    main(sys.argv[1:])
