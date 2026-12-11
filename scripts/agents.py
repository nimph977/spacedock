#!/usr/bin/env python3
"""What coding agents the dock's windows hold, as one JSON object.

    agents.py [--t3] <window pid>...
    agents.py --t3-only

  procs     { pid: [[comm, argv0, argv1], ...] } matching agent processes
            under each window
  herdr     { pid: session } windows showing a herdr session
  sessions  { session: [agent, ...] } each such session's agents, from its
            server's snapshot
  t3        T3 Code's recent threads (with --t3 or --t3-only), or null

Everything here is read, never written: /proc, herdr's socket API and T3
Code's database, opened read-only. Values are printed as JSON strings and the
dock draws them as plain text.
"""

import json
import os
import re
import sys

PROCS_PER_WINDOW = 256
SNAPSHOT_CAP = 2 * 1024 * 1024
SESSION_NAME = re.compile(r"^[A-Za-z0-9._-]{1,64}$")

AGENT_IDS = frozenset((
    "claude", "codex", "grok", "opencode", "agy", "copilot", "crush",
    "cursor-agent", "hermes", "muse", "omp", "ori", "pi", "kimi", "qwen",
    "dsh", "mcode", "freebuff", "kilo", "devin", "amp", "openclaw",
))
INTERPRETERS = frozenset(("node", "bun", "deno", "python", "python3"))


def read(path):
    try:
        with open(path, "rb") as f:
            return f.read()
    except OSError:
        return b""


def proc_tree():
    """Return (children_by_ppid, comm_by_pid) from a single /proc/*/stat pass."""
    children = {}
    comms = {}
    for name in os.listdir("/proc"):
        if not name.isdigit():
            continue
        raw = read(f"/proc/{name}/stat")
        if not raw:
            continue
        lpar = raw.find(b"(")
        rpar = raw.rfind(b") ")
        if lpar < 0 or rpar <= lpar:
            continue
        tail = raw[rpar + 2:].split(None, 2)
        if len(tail) < 2:
            continue
        try:
            pid = int(name)
            ppid = int(tail[1])
        except ValueError:
            continue
        comms[pid] = raw[lpar + 1:rpar].decode(errors="replace")
        bucket = children.get(ppid)
        if bucket is None:
            children[ppid] = [pid]
        else:
            bucket.append(pid)
    return children, comms


def read_argv(pid):
    raw = read(f"/proc/{pid}/cmdline")
    if not raw:
        return []
    return [a.decode(errors="replace") for a in raw.split(b"\0") if a]


def is_agent_proc(comm, argv0, argv1):
    if comm in AGENT_IDS:
        return True
    b0 = os.path.basename(argv0) if argv0 else ""
    if b0 in AGENT_IDS:
        return True
    if comm in INTERPRETERS or b0 in INTERPRETERS:
        if argv1 and os.path.basename(argv1) in AGENT_IDS:
            return True
    return False


def herdr_session(argv):
    """The session a herdr client shows, or None for anything else."""
    if not argv or os.path.basename(argv[0]) != "herdr" or (len(argv) > 1 and argv[1] in ("server", "api", "agent", "session")):
        return None
    if "--remote" in argv or "--machine" in argv:
        return None
    if "--session" in argv:
        i = argv.index("--session")
        name = argv[i + 1] if i + 1 < len(argv) else ""
        return name if SESSION_NAME.match(name) else None
    return "default"


def snapshot(session):
    import subprocess
    cmd = ["herdr"] + ([] if session == "default" else ["--session", session]) + ["api", "snapshot"]
    try:
        raw = subprocess.run(cmd, capture_output=True, timeout=2).stdout[:SNAPSHOT_CAP]
        agents = json.loads(raw)["result"]["snapshot"]["agents"]
    except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError):
        return []
    keep = ("agent", "agent_status", "terminal_title_stripped", "cwd", "pane_id")
    return [{k: a.get(k) for k in keep} for a in agents[:64] if isinstance(a, dict)]


# T3 Code's latest run per thread, its pending questions and approvals, and
# when it was last opened. Threads that work or wait come first, then the
# most recently touched; subagent threads belong to their parent.
# shortcut: reads T3 Code's own database schema (statev2), which may change
# in an update; switch to a `t3 thread list` across projects if T3 grows one.
T3_QUERY = """
SELECT t.thread_id AS id, t.title AS title, r.status AS run, r.completed_at AS completedAt,
  (SELECT count(*) FROM orchestration_v2_projection_runtime_requests q
    WHERE q.thread_id = t.thread_id AND q.status = 'pending' AND q.kind <> 'auth_refresh') AS pending,
  json_extract(t.payload_json, '$.lastVisitedAt') AS lastVisitedAt,
  json_extract(t.payload_json, '$.settledAt') AS settledAt
FROM orchestration_v2_projection_threads t
LEFT JOIN orchestration_v2_projection_runs r ON r.run_id = (
  SELECT run_id FROM orchestration_v2_projection_runs WHERE thread_id = t.thread_id ORDER BY ordinal DESC LIMIT 1)
WHERE t.deleted_at IS NULL AND t.archived_at IS NULL
  AND json_extract(t.payload_json, '$.lineage.parentThreadId') IS NULL
ORDER BY (r.status IN ('queued', 'preparing', 'starting', 'running', 'waiting') OR pending > 0) DESC,
  max(t.updated_at, coalesce(r.completed_at, '')) DESC
LIMIT 12
"""


def t3_threads():
    home = os.environ.get("T3CODE_HOME") or os.path.expanduser("~/.t3")
    path = os.path.join(home, "userdata", "statev2.sqlite")
    if not os.path.exists(path):
        return None
    import sqlite3
    try:
        db = sqlite3.connect(f"file:{path}?mode=ro", uri=True, timeout=1)
        try:
            db.row_factory = sqlite3.Row
            return [dict(row) for row in db.execute(T3_QUERY)]
        finally:
            db.close()
    except sqlite3.Error:
        return None


def main(args):
    if "--t3-only" in args:
        json.dump(t3_threads(), sys.stdout)
        return

    t3 = "--t3" in args
    pids = {int(a) for a in args if a.isdigit()}
    procs, herdr, sessions = {}, {}, {}

    if pids:
        children, comms = proc_tree()
        for window in pids:
            matched = []
            visited = 0
            stack = list(children.get(window, ()))
            while stack and visited < PROCS_PER_WINDOW:
                pid = stack.pop()
                visited += 1
                comm = comms.get(pid, "")
                argv = read_argv(pid)
                argv0 = argv[0] if argv else ""
                argv1 = argv[1] if len(argv) > 1 else ""
                if is_agent_proc(comm, argv0, argv1):
                    matched.append([comm, argv0, argv1])
                if argv:
                    session = herdr_session(argv)
                    if session and str(window) not in herdr:
                        herdr[str(window)] = session
                kids = children.get(pid)
                if kids:
                    stack.extend(kids)
            if matched:
                procs[str(window)] = matched
        for session in set(herdr.values()):
            sessions[session] = snapshot(session)

    json.dump({"procs": procs, "herdr": herdr, "sessions": sessions, "t3": t3_threads() if t3 else None}, sys.stdout)


if __name__ == "__main__":
    main(sys.argv[1:])
