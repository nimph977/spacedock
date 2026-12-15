"""One bounded read or revision-checked update of Spacedock's user state.

A single journal under the directory lock covers the settings and at most
ten layouts. Never replay a rotation: Lua claims a one-use ticket and
records the outcome even if hyprctl or the settings worker disappears.
"""
import contextlib
import fcntl
import hashlib
import json
import math
import os
import re
import secrets
import stat
import subprocess
import sys
import time
from pathlib import Path

JOURNAL = ".spacedock-pending"
CONFIG = "spacedock.json"
LIMIT = 256 * 1024
LAYOUT_LIMIT = 16384
JOURNAL_LIMIT = 2 * LIMIT + LAYOUT_LIMIT  # Two pin maps plus the transaction.
DIRECTORY = os.O_DIRECTORY | os.O_NOFOLLOW | os.O_RDONLY


class PendingMove(BlockingIOError):
    """Only the compositor can complete this ticket."""


def require(condition):
    if not condition:
        raise ValueError("Unexpected or changed state")


def directory(stack, root, *parts):
    fd = os.open(root, DIRECTORY)
    stack.callback(os.close, fd)
    for part in parts:
        fd = os.open(part, DIRECTORY, dir_fd=fd)
        stack.callback(os.close, fd)
    st = os.fstat(fd)
    require(st.st_uid == os.getuid() and not st.st_mode & 0o022)
    return fd


def read(fd, name, limit):
    try:
        src = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=fd)
    except FileNotFoundError:
        return None
    with os.fdopen(src, "rb") as stream:
        st = os.fstat(src)
        require(stat.S_ISREG(st.st_mode) and st.st_uid == os.getuid()
                and st.st_nlink == 1 and st.st_size <= limit)
        data = stream.read(limit + 1)
        require(len(data) == st.st_size and os.fstat(src).st_ctime_ns == st.st_ctime_ns)
        return st.st_ino, st.st_mtime_ns, data


def revision(snapshot):
    if snapshot is None:
        return "missing"
    inode, mtime, data = snapshot
    return f"{inode}-{mtime}-{hashlib.sha256(data).hexdigest()}"


def write(fd, name, data):
    dst = os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=fd)
    try:
        with os.fdopen(dst, "wb") as stream:
            stream.write(data)
            stream.flush()
            os.fsync(dst)
            st = os.fstat(dst)
        return revision((st.st_ino, st.st_mtime_ns, data))
    except Exception:
        remove(fd, name)
        raise


def remove(fd, name):
    with contextlib.suppress(FileNotFoundError):
        os.unlink(name, dir_fd=fd)


def swap(fd, name, staged, old, new):
    """Keep the displaced inode, including any edit since the last read.

    Linux renameat2 exchanges two files atomically. Creation and deletion
    move the only file to an empty slot without clobbering a late arrival.
    """
    import ctypes
    rename = ctypes.CDLL(None, use_errno=True).renameat2
    src, dst = (name, staged) if new == "missing" else (staged, name)
    flags = 1 if "missing" in (old, new) else 2  # RENAME_NOREPLACE / RENAME_EXCHANGE
    if rename(fd, src.encode(), fd, dst.encode(), flags) != 0:
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error))


def validate(value, depth=0):
    require(depth <= 16)
    if isinstance(value, dict):
        require(len(value) <= 1024)
        for key, child in value.items():
            require(len(key) <= 512)
            validate(child, depth + 1)
    elif isinstance(value, list):
        require(len(value) <= 1024)
        for child in value:
            validate(child, depth + 1)
    elif isinstance(value, float):
        require(math.isfinite(value))
    elif isinstance(value, str):
        require(len(value) <= 4096 and "\x00" not in value)


def checked(value):
    require(isinstance(value, dict))
    validate(value)
    if "pins" in value:
        pins = value["pins"]
        require(isinstance(pins, dict) and len(pins) <= 100
                and all(isinstance(group, list) for group in pins.values())
                and sum(map(len, pins.values())) <= 1024)
    if "folders" in value:
        require(isinstance(value["folders"], list) and len(value["folders"]) <= 64)
    return value


def layout(snapshot, number):
    if snapshot is None:
        return None
    field = rf'workspace\s*=\s*"{number}"\s*,\s*mode' if number else "default"
    match = re.fullmatch(r'\s*o\.workspace_mode\(\{\s*' + field
                         + r'\s*=\s*"(dwindle|scrolling|floating)"\s*\}\)\s*',
                         snapshot[2].decode("utf-8"))
    require(match)
    return match[1]


def check_ids(ids):
    require(isinstance(ids, list) and 2 <= len(ids) <= 10
            and all(type(i) is int and 1 <= i <= 99 for i in ids)
            and len(set(ids)) == len(ids) and len({(i - 1) // 10 for i in ids}) == 1)


def state_root():
    return os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state"


def check_guests(stack, ids):
    try:
        monitors = directory(stack, state_root(), "omarchy", "monitors")
    except FileNotFoundError:
        return
    guests = read(monitors, "workspaces-merged", LAYOUT_LIMIT)
    if guests:
        for line in guests[2].splitlines():
            guest = re.fullmatch(rb"(\d+)\t(\d+)\t.+", line)
            require(guest and not set(ids).intersection(map(int, guest.groups())))


def locations(stack, fd, ids):
    files = {CONFIG: (fd, LIMIT)}
    if ids:
        try:
            layouts = directory(stack, state_root(), "omarchy", "workspace-layouts")
        except FileNotFoundError:
            layouts = None
        for number in [*ids, "default"]:
            files[f"{number}.lua"] = (layouts, LAYOUT_LIMIT)
    return files


def snapshots(files):
    return {name: read(fd, name, limit) if fd is not None else None
            for name, (fd, limit) in files.items()}


def modes_of(files, ids):
    return {i: layout(files[f"{i}.lua"], i) for i in ids}, layout(files["default.lua"], None)


def command(ids, modes, default, token):
    # No user-supplied Lua. Only validated ids, modes and a random hex ticket.
    path = str(Path(__file__).with_name("reorder.lua"))
    script = '"' + ''.join(f'\\{b:03d}' for b in os.fsencode(path)) + '"'
    values = ",".join(f'[{i}]="{mode}"' for i, mode in modes.items() if mode)
    fallback = f'"{default}"' if default else "nil"
    ticket = f'"{token}"' if token else "false"
    return (f"return assert(loadfile({script}))("
            + "{" + ",".join(map(str, ids)) + "},{" + values + "}," + fallback + "," + ticket + ")")


def dispatch(lua):
    with subprocess.Popen(["/usr/bin/hyprctl", "repl", lua], stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL) as proc:
        try:
            proc.wait(timeout=2)
            require(proc.returncode == 0 and proc.stdout.read(64).strip() == b"spacedock-ok")
        finally:
            if proc.poll() is None:
                proc.kill()


def stage(fd, files, before, updates, ids, token):
    # The hidden files never end in .lua. Omarchy must not load a backup.
    entries = {}
    prefix = ".spacedock-" + token
    created = []
    try:
        for name, snapshot in before.items():
            dest, limit = files[name]
            old = new = revision(snapshot)
            if name in updates:
                data = updates[name]
                new = "missing"
                if data is not None:
                    require(len(data) <= limit)
                    tmp = prefix + "." + name + ".tmp"
                    new = write(dest, tmp, data)
                    created.append((dest, tmp))
            entries[name] = [old, new]
        for dest in {dest for dest, _ in created}:
            os.fsync(dest)
        job = dict(ids=ids, token=token, entries=entries, session=os.getenv("HYPRLAND_INSTANCE_SIGNATURE"))
        if ids and CONFIG in updates:
            previous = json.loads(before[CONFIG][2]) if before[CONFIG] else {}
            job["pins"] = [previous.get("pins"), json.loads(updates[CONFIG]).get("pins")]
        data = json.dumps(job, ensure_ascii=False, separators=(",", ":")).encode()
        require(len(data) <= JOURNAL_LIMIT)
        tmp = prefix + ".journal"
        write(fd, tmp, data)
        created.append((fd, tmp))
        os.replace(tmp, JOURNAL, src_dir_fd=fd, dst_dir_fd=fd)
    except Exception:
        for dest, name in created:
            remove(dest, name)
        raise
    os.fsync(fd)
    return job


def install(files, job):
    for name, (old, new) in job["entries"].items():
        if old == new:
            continue
        fd, limit = files[name]
        tmp = ".spacedock-" + job["token"] + "." + name + ".tmp"
        require(revision(read(fd, name, limit)) == old)
        swap(fd, name, tmp, old, new)
        os.fsync(fd)
        require(revision(read(fd, tmp, limit)) == old)


def recover_file(fd, name, tmp, limit, old, new, committed):
    """Undo only our revision. If another writer won, keep their file."""
    def version(path):
        try:
            return revision(read(fd, path, limit))
        except (ValueError, OSError):
            return "unreadable"

    staged = version(tmp)
    # A writer may have opened the old inode before the exchange and
    # finished writing after it. Return that edit if the public name still
    # holds our version, including during recovery of an interrupted undo.
    foreign = staged not in (old, new, "missing")
    if not committed or foreign:
        current = version(name)
        if current == new or (current == old and foreign):
            if staged == "missing" and "missing" not in (old, new):
                raise ValueError("Missing recovery file")
            if staged != current:
                try:
                    swap(fd, name, tmp, current, staged)
                except (FileExistsError, FileNotFoundError):
                    # A concurrent creation or deletion won. Keep it.
                    if version(name) == current:
                        raise
                else:
                    displaced = version(tmp)
                    if displaced != current and version(name) == staged:
                        # An edit raced even the rollback. Give it back once.
                        swap(fd, name, tmp, staged, displaced)
                staged = version(tmp)
    if staged in (old, new):
        remove(fd, tmp)
    elif staged != "missing":
        print("Spacedock kept a concurrent edit in", tmp, file=sys.stderr)
    os.fsync(fd)


def reconcile_pins(fd, pair, committed):
    """Keep independent edits to either inode, with pins matching Lua's result."""
    snapshot = read(fd, CONFIG, LIMIT)
    if not snapshot or pair[0] == pair[1]:
        return False
    data = checked(json.loads(snapshot[2]))
    target = pair[int(committed)]
    if data.get("pins") == target:
        return True
    # A third pin map is an explicit competing edit. Never overwrite it.
    if data.get("pins") != pair[int(not committed)]:
        return False
    if target is None:
        data.pop("pins", None)
    else:
        data["pins"] = target
    merged = (json.dumps(checked(data), ensure_ascii=False, indent=2, allow_nan=False) + "\n").encode()
    require(len(merged) <= LIMIT)
    tmp = ".spacedock-" + secrets.token_hex(16) + ".merge"
    old = revision(snapshot)
    new = write(fd, tmp, merged)
    swap(fd, CONFIG, tmp, old, new)
    # If a second writer won the exchange, restore their version and retry
    # through the journal on the next read.
    if revision(read(fd, tmp, LIMIT)) != old:
        recover_file(fd, CONFIG, tmp, LIMIT, old, new, False)
        raise BlockingIOError("Configuration changed during merge")
    os.fsync(fd)
    remove(fd, tmp)
    return True


def settle(stack, fd, job):
    """Also runs on the next request if the worker died at any step."""
    token, ids, entries = job["token"], job["ids"], job["entries"]
    require(isinstance(token, str) and re.fullmatch("[0-9a-f]{32}", token))
    if ids != []:
        check_ids(ids)
    files = locations(stack, fd, ids)
    require(isinstance(entries, dict) and files.keys() == entries.keys())
    for name, pair in entries.items():
        require(isinstance(pair, list) and len(pair) == 2
                and all(re.fullmatch(r"missing|[0-9]+--?[0-9]+-[a-f0-9]{64}", rev) for rev in pair)
                and (name != "default.lua" or pair[0] == pair[1]))
    prefix = ".spacedock-" + token
    # Cancel an unclaimed ticket first. A late IPC request can no longer run.
    remove(fd, prefix + ".ready")
    session = os.getenv("HYPRLAND_INSTANCE_SIGNATURE")
    restarted = session and job["session"] and session != job["session"]
    if os.access(prefix + ".running", os.F_OK, dir_fd=fd, follow_symlinks=False):
        if not restarted:
            raise PendingMove(token)
        remove(fd, prefix + ".running")
    committed = read(fd, prefix + ".ok", 0) is not None
    os.fsync(fd)
    for name, (old, new) in reversed(entries.items()):
        if old != new:
            dest, limit = files[name]
            if dest is not None:
                recover_file(dest, name, prefix + "." + name + ".tmp", limit, old, new, committed)

    success = committed
    if ids:
        # Omarchy can change a mode (or the default) without our lock.
        # Apply the final files to the current ids, never rotate a second time.
        try:
            current = snapshots({name: loc for name, loc in files.items() if name != CONFIG})
            expected = 1 if committed else 0
            # A fresh compositor may already have loaded the staged files.
            if restarted or any(revision(value) != entries[name][expected] for name, value in current.items()):
                dispatch(command(ids, *modes_of(current, ids), None))
        except (ValueError, OSError, subprocess.SubprocessError):
            print("Spacedock could not refresh workspace modes", file=sys.stderr)
            success = False

    matches = revision(read(fd, CONFIG, LIMIT)) == entries[CONFIG][int(committed)]
    if not matches and ids and "pins" in job:
        matches = reconcile_pins(fd, job["pins"], committed)
    remove(fd, JOURNAL)
    os.fsync(fd)
    remove(fd, prefix + ".ok")
    return success and matches


def process(request):
    with contextlib.ExitStack() as stack:
        fd = directory(stack, Path.home(), ".config", "omarchy")
        for attempt in range(6):
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if attempt == 5:
                    raise
                time.sleep(0.05)
        pending = read(fd, JOURNAL, JOURNAL_LIMIT)
        recovered = False
        if pending:
            prior = json.loads(pending[2])
            recovered = settle(stack, fd, prior) and prior["token"] == request.get("ticket")

        op = request["op"]
        require(op in ("read", "move", "save"))
        ids = request["ids"] if op == "move" else []
        if op == "move":
            check_ids(ids)
            check_guests(stack, ids)
        files = locations(stack, fd, ids)
        before = snapshots(files)
        current = before[CONFIG]
        raw = checked(json.loads(current[2].decode("utf-8"))) if current else {}
        if op == "read" and "ticket" in request:
            return dict(revision=revision(current), value=raw, moved=recovered)
        if request == {"op": "read"}:
            return dict(revision=revision(current), value=raw)

        require(op != "read" and request.get("revision") == revision(current))
        changes = request["changes"]
        require(isinstance(changes, dict))
        updates = {}
        token = secrets.token_hex(16)
        if ids:
            modes, default = modes_of(before, ids)
            for offset, src in enumerate(ids):
                dst = ids[offset - 1]
                if modes[src] != modes[dst]:
                    text = f'o.workspace_mode({{ workspace = "{dst}", mode = "{modes[src]}" }})\n'
                    updates[f"{dst}.lua"] = text.encode() if modes[src] else None
        if changes:
            raw.update(changes)
            updates[CONFIG] = (json.dumps(checked(raw), ensure_ascii=False, indent=2, allow_nan=False) + "\n").encode()
        job = stage(fd, files, before, updates, ids, token)
        try:
            install(files, job)
            installed = snapshots(locations(stack, fd, ids))
            require(all(revision(installed[name]) == pair[1] for name, pair in job["entries"].items()))
            if ids:
                # An editor may still hold the old inode after the exchange.
                for name, (old, new) in job["entries"].items():
                    if old != new:
                        dest, limit = files[name]
                        tmp = ".spacedock-" + token + "." + name + ".tmp"
                        require(revision(read(dest, tmp, limit)) == old)
                write(fd, ".spacedock-" + token + ".ready", b"")
                # The ticket, not the client exit status, decides the outcome.
                with contextlib.suppress(ValueError, OSError, subprocess.SubprocessError):
                    dispatch(command(ids, modes, default, token))
            else:
                write(fd, ".spacedock-" + token + ".ok", b"")
        except Exception:
            settle(stack, fd, job)
            raise
        require(settle(stack, fd, job))
        if ids:
            current = read(fd, CONFIG, LIMIT)
            return dict(revision=revision(current), value=checked(json.loads(current[2])) if current else {})
        return dict(revision=job["entries"][CONFIG][1])


if __name__ == "__main__":
    try:
        line = sys.stdin.buffer.readline(2 * LIMIT + 1)
        require(line.endswith(b"\n"))
        result = process(json.loads(line))
        print(json.dumps(result, ensure_ascii=False, allow_nan=False, separators=(",", ":")))
    except PendingMove as pending:
        print(json.dumps({"waiting": str(pending)}))
        sys.exit(os.EX_TEMPFAIL)
    except BlockingIOError:
        sys.exit(os.EX_TEMPFAIL)
    except (ValueError, KeyError, TypeError, RecursionError, OSError, subprocess.SubprocessError):
        sys.exit(1)
