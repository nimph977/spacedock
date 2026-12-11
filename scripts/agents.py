#!/usr/bin/env python3
"""What coding agents the dock's windows hold, as one JSON object.

    agents.py [--t3] <window pid>...

  procs     { pid: [[comm, argv0, argv1], ...] } the processes under each
            window, for the dock to recognise an agent among them
  herdr     { pid: session } windows showing a herdr session
  sessions  { session: [agent, ...] } each such session's agents, from its
            server's snapshot
  t3        T3 Code's recent threads (with --t3), or null

Everything here is read, never written: /proc, herdr's socket API and T3
Code's database, opened read-only. Values are printed as JSON strings and the
dock draws them as plain text.
"""

import json
import os
import re
import sqlite3
import subprocess
import sys

PROCS_PER_WINDOW = 256
SNAPSHOT_CAP = 2 * 1024 * 1024
SESSION_NAME = re.compile(r"^[A-Za-z0-9._-]{1,64}$")


def read(path):
    try:
        with open(path, "rb") as f:
            return f.read()
    except OSError:
        return b""


def processes():
    """{ pid: (ppid, comm, argv) } for every process."""
    out = {}
    for name in os.listdir("/proc"):
        if not name.isdigit():
            continue
        stat = read(f"/proc/{name}/stat").decode(errors="replace")
        # comm sits in parentheses and may hold spaces; ppid follows the state.
        tail = stat.rpartition(") ")[2].split()
        if len(tail) < 2:
            continue
        comm = read(f"/proc/{name}/comm").decode(errors="replace").strip()
        argv = [a.decode(errors="replace") for a in read(f"/proc/{name}/cmdline").split(b"\0") if a]
        out[int(name)] = (int(tail[1]), comm, argv)
    return out


def herdr_session(argv):
    """The session a herdr client shows, or None for anything else."""
    if os.path.basename(argv[0]) != "herdr" or len(argv) > 1 and argv[1] in ("server", "api", "agent", "session"):
        return None
    if "--remote" in argv or "--machine" in argv:
        return None
    if "--session" in argv:
        i = argv.index("--session")
        name = argv[i + 1] if i + 1 < len(argv) else ""
        return name if SESSION_NAME.match(name) else None
    return "default"


def snapshot(session):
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
    t3 = "--t3" in args
    pids = {int(a) for a in args if a.isdigit()}
    table = processes()
    children = {}
    for pid, (ppid, _, _) in table.items():
        children.setdefault(ppid, []).append(pid)

    procs, herdr, sessions = {}, {}, {}
    for window in pids:
        seen, stack = [], list(children.get(window, []))
        while stack and len(seen) < PROCS_PER_WINDOW:
            pid = stack.pop()
            _, comm, argv = table[pid]
            seen.append([comm, argv[0] if argv else "", argv[1] if len(argv) > 1 else ""])
            session = herdr_session(argv) if argv else None
            if session and str(window) not in herdr:
                herdr[str(window)] = session
            stack.extend(children.get(pid, []))
        if seen:
            procs[str(window)] = seen
    for session in set(herdr.values()):
        sessions[session] = snapshot(session)

    json.dump({"procs": procs, "herdr": herdr, "sessions": sessions, "t3": t3_threads() if t3 else None}, sys.stdout)


if __name__ == "__main__":
    main(sys.argv[1:])
