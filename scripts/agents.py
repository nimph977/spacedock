#!/usr/bin/env python3
"""Read the dock's agent data as JSON."""

import _json
import posix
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

_SESSION_CHARS = frozenset("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
_PANE_CHARS = _SESSION_CHARS | frozenset(":")
_SIMPLE_INTERPRETERS = frozenset(("node", "nodejs", "bun", "deno", "python", "python3"))

AGENT_IDS = frozenset((
    "claude", "codex", "grok", "opencode", "agy", "copilot", "crush",
    "cursor-agent", "hermes", "muse", "omp", "ori", "pi", "kimi", "qwen",
    "dsh", "mcode", "freebuff", "kilo", "devin", "amp", "openclaw",
))
_AGENT_BYTES = {a.encode(): a for a in AGENT_IDS}
AGENT_PREFIXES = tuple(name + "-" for name in AGENT_IDS)
_HOSTS_B = frozenset(name[:15].encode() for name in (
    "ghostty", "kitty", "alacritty", "foot", "footclient", "wezterm", "wezterm-gui",
    "konsole", "gnome-terminal-server", "gnome-terminal", "kgx", "xfce4-terminal",
    "tilix", "xterm", "st", "uxterm", "urxvt", "rio", "cosmic-term", "ptyxis",
    "terminator", "terminology", "contour", "warp-terminal", "tabby", "qterminal",
    "code", "code-oss", "codium", "cursor", "zed", "zed-editor", "antigravity",
))
_enc_str = _json.encode_basestring_ascii


def _is_session_name(s):
    return 1 <= len(s) <= 64 and set(s) <= _SESSION_CHARS


def _is_pane_id(s):
    return 1 <= len(s) <= 64 and s[0].isascii() and s[0].isalnum() and set(s) <= _PANE_CHARS


def _is_interpreter(s):
    return s in _SIMPLE_INTERPRETERS or (s.startswith("python3.") and len(s) > 8 and s[8:].isascii() and s[8:].isdigit())


def _is_versioned(s):
    t = s[1:] if s.startswith("v") else s
    dot = t.find(".")
    return dot > 0 and t[:dot].isascii() and t[:dot].isdigit()


def _base(path, sep="/"):
    i = path.rfind(sep)
    return path[i + 1:] if i >= 0 else path


def _dumps(value):
    t = type(value)
    if t is dict:
        return "{" + ",".join(_enc_str(str(k)) + ":" + _dumps(v) for k, v in value.items()) + "}"
    if t is list:
        return "[" + ",".join(_dumps(v) for v in value) + "]"
    if t is str:
        return _enc_str(value)
    if t is int:
        return str(value)
    if value is None:
        return "null"
    if t is bool:
        return "true" if value else "false"
    import json
    return json.dumps(value, separators=(",", ":"))


def read(path, limit):
    try:
        fd = posix.open(path, posix.O_RDONLY)
        try:
            return posix.read(fd, limit)
        finally:
            posix.close(fd)
    except OSError:
        return b""


def is_host(window):
    return read(f"{PROC}/{window}/comm", 64).strip().lower() in _HOSTS_B


def scan_window(window, boundaries, want_logo):
    logo = session = None
    seen = {window}
    stopped = set()
    queue = [(window, 0)]
    budget = TASKS_PER_WINDOW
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
                continue
        if not budget or depth >= MAX_DEPTH:
            continue
        try:
            with posix.scandir(f"{PROC}/{pid}/task") as tasks:
                for task in tasks:
                    if not budget:
                        break
                    budget -= 1
                    for token in read(f"{task.path}/children", 4096).split():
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
            pass
    seen.discard(window)
    return logo, session, {"children": sorted(seen), "boundaries": sorted(stopped)}


def herdr_session(argv):
    if not argv or _base(argv[0]) != "herdr":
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
    return session if _is_session_name(session) and not session.startswith("-") else None


def identify(pid):
    comm_b = read(f"{PROC}/{pid}/comm", 64).removesuffix(b"\n")
    hit = _AGENT_BYTES.get(comm_b)
    if hit is not None:
        return hit, None
    comm = comm_b.decode(errors="replace")
    if comm != "herdr" and not (
        _is_interpreter(comm) or comm == "MainThread"
        or comm.startswith(AGENT_PREFIXES) or _is_versioned(comm)
    ):
        return None
    raw = read(f"{PROC}/{pid}/cmdline", 4097)
    if comm == "herdr":
        if len(raw) > 4096 or not raw.endswith(b"\0"):
            return None, None
        return None, herdr_session(raw[:-1].decode(errors="replace").split("\0"))
    argv = raw.split(b"\0", 2)[:-1]
    names = [_base(a, b"/").decode(errors="replace") for a in argv]
    if names and names[0] in AGENT_IDS:
        return names[0], None
    if len(names) == 2 and (_is_interpreter(comm) or _is_interpreter(names[0])) and names[1] in AGENT_IDS:
        return names[1], None
    return None


def read_snapshot(cmd, deadline):
    import select
    import subprocess
    data = bytearray()
    with subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as proc:
        try:
            while len(data) <= SNAPSHOT_CAP:
                left = deadline - time.monotonic()
                if left <= 0 or not select.select([proc.stdout], [], [], left)[0]:
                    return None
                chunk = posix.read(proc.stdout.fileno(), min(65536, SNAPSHOT_CAP + 1 - len(data)))
                if not chunk:
                    return data if proc.wait(timeout=max(0, deadline - time.monotonic())) == 0 else None
                data.extend(chunk)
        finally:
            if proc.poll() is None:
                proc.kill()
    return None


def snapshot(session, deadline, want_rows, pane_id=None):
    import json
    import subprocess
    cmd = ["herdr"] + ([] if session == "default" else ["--session", session]) + ["api", "snapshot"]
    try:
        agents = json.loads(read_snapshot(cmd, deadline))["result"]["snapshot"]["agents"]
    except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError, RecursionError):
        return None
    if not isinstance(agents, list):
        return None
    ranks = {"blocked": 3, "working": 2, "done": 1}
    valid = [a for a in agents if isinstance(a, dict) and isinstance(a.get("agent"), str)
             and _is_session_name(a["agent"]) and (pane_id is None or a.get("pane_id") == pane_id)]
    if len(valid) > MENU_ROWS:
        valid.sort(key=lambda a: ranks.get(str(a.get("agent_status")), 0), reverse=True)
    result = []
    for a in valid[:MENU_ROWS]:
        status = a.get("agent_status")
        row = {"agent": a["agent"], "agent_status": status if status in ("working", "blocked", "done") else ""}
        if want_rows:
            title, cwd, pane = a.get("terminal_title_stripped"), a.get("cwd"), a.get("pane_id")
            if not isinstance(title, str) or not title:
                title = _base(cwd) if isinstance(cwd, str) else ""
            row["title"] = title[:128]
            row["pane_id"] = pane if isinstance(pane, str) and _is_pane_id(pane) else ""
        result.append(row)
    return result


def t3_threads(thread_id=None):
    import os
    home = os.environ.get("T3CODE_HOME") or os.path.expanduser("~/.t3")
    path = os.path.join(home, "userdata", "statev2.sqlite")
    if not os.path.exists(path):
        return None
    import sqlite3
    from urllib.parse import quote
    vis = (" WHERE t.deleted_at IS NULL AND t.archived_at IS NULL"
           " AND json_extract(t.payload_json,'$.lineage.parentThreadId') IS NULL")
    try:
        db = sqlite3.connect("file://" + quote(os.path.abspath(path), safe="/") + "?mode=ro", uri=True, timeout=1)
        try:
            deadline = time.monotonic() + 1
            db.set_progress_handler(lambda: time.monotonic() >= deadline, 10000)
            db.row_factory = sqlite3.Row
            if thread_id is not None:
                q = "SELECT t.thread_id AS id FROM orchestration_v2_projection_threads t" + vis + " AND t.thread_id=json_extract(?,'$') LIMIT 1"
                return [dict(row) for row in db.execute(q, (thread_id,))]
            q = ("WITH latest AS (SELECT thread_id,status,completed_at,max(ordinal) FROM orchestration_v2_projection_runs GROUP BY thread_id),"
                 "threads AS MATERIALIZED (SELECT t.thread_id AS id,substr(t.title,1,128) AS title,substr(r.status,1,32) AS run,"
                 "max(t.updated_at,coalesce(r.completed_at,'')) AS recent,substr(r.completed_at,1,64) AS completedAt,"
                 "t.thread_id IN (SELECT thread_id FROM orchestration_v2_projection_runtime_requests WHERE status='pending' AND kind<>'auth_refresh' AND thread_id IS NOT NULL) AS pending,"
                 "substr(json_extract(t.payload_json,'$.lastVisitedAt'),1,64) AS lastVisitedAt,"
                 "substr(json_extract(t.payload_json,'$.settledAt'),1,64) AS settledAt"
                 " FROM orchestration_v2_projection_threads t LEFT JOIN latest r ON r.thread_id=t.thread_id" + vis + "),"
                 "states AS (SELECT *,CASE WHEN pending OR run='waiting' THEN 3"
                 " WHEN run IN ('queued','preparing','starting','running') THEN 2"
                 " WHEN coalesce(settledAt,'')<>'' OR coalesce(completedAt,'')<=coalesce(lastVisitedAt,'') THEN 0"
                 " WHEN run='failed' THEN 3 WHEN run='completed' THEN 1 ELSE 0 END AS priority FROM threads)"
                 " SELECT id,title,run,pending,completedAt,lastVisitedAt,settledAt,"
                 "max(priority) OVER () AS strongest,sum(priority=2) OVER () AS workingCount FROM states"
                 " ORDER BY (pending OR coalesce(run,'')='waiting') DESC,priority DESC,recent DESC LIMIT 12")
            return [dict(row) for row in db.execute(q)]
        finally:
            db.close()
    except sqlite3.Error:
        return None


def session_snapshots(clients, want_rows, pane_id=None, rotating=False):
    if not clients:
        return {}, [], []
    deadline = time.monotonic() + 2
    sessions = {}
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
    cand = sorted(roots - skip, key=lambda p: (p <= after, p)) if after else sorted(roots - skip)
    hosts = [pid for pid in cand if is_host(pid)]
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
    deferred = [name for name in slow if name != priority] + names[MAX_SESSIONS:]
    if deferred:
        resume = clients[deferred[0]]
    if priority in untried:
        deferred.append(priority)
    return {"procs": procs, "herdr": herdr, "sessions": sessions, "trees": trees,
            "deferredSessions": deferred, "deferred": hosts[MAX_WINDOWS:], "after": resume,
            "t3": t3_threads() if "--t3" in args else None}


def main(args):
    thread_id = next((arg[9:] for arg in args if arg.startswith("--thread=")), None)
    sys.stdout.write(_dumps(t3_threads(thread_id) if "--t3-only" in args else scan(args)))


if __name__ == "__main__":
    import signal
    signal.signal(signal.SIGTERM, lambda signum, frame: sys.exit(128 + signum))
    main(sys.argv[1:])
