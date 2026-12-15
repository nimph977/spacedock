#!/usr/bin/env python3
"""Move local paths to Trash or verify and remove a bounded GVfs snapshot."""

from contextlib import contextmanager
import ctypes
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import signal
import stat
import sys

from gi.repository import Gio, GLib


MAX_ITEMS = 4096           # Also bound the contents of trashed directories.
MAX_DEPTH = 32
MAX_INPUT = 2 * 1024 * 1024
MAX_INFO = 64 * 1024
MAX_LOG = 8 * 1024 * 1024  # Up to MAX_ITEMS names, escaped for JSON.
PENDING = "trash-pending.json"
VOLUME_ID = ".spacedock-volume"
NOFOLLOW = Gio.FileQueryInfoFlags.NOFOLLOW_SYMLINKS
RENAME_NOREPLACE = 1
libc = ctypes.CDLL(None, use_errno=True)
cancelled = False


class Changed(Exception):
    pass


def cancel(*_):
    # Let the current rename finish and unwind enclosing directory claims
    # before timeout resorts to SIGKILL.
    global cancelled
    cancelled = True


def move(paths):
    if (not isinstance(paths, list) or not 0 < len(paths) <= MAX_ITEMS
            or not all(isinstance(p, str) and p.startswith("/") and p.strip("/")
                       and "\0" not in p and not {".", ".."}.intersection(p.split("/")) for p in paths)):
        raise ValueError
    # GIO also accepts paths inside Trash. Re-trashing files there can
    # orphan their .trashinfo, or move the restore metadata itself.
    # Resolve parents only: trashing an outside symlink moves the link.
    data = Path(GLib.get_user_data_dir())
    protected = [(data / folder).resolve() for folder in ("Trash", "spacedock")]
    reserved = {".Trash", f".Trash-{os.getuid()}"}
    for path in paths:
        entry = Path(path)
        src = entry.parent.resolve() / entry.name
        if (any(src.is_relative_to(folder) or folder.is_relative_to(src) for folder in protected)
                or reserved.intersection(src.parts)):
            raise ValueError
    ok = True
    for path in paths:
        try:
            if not Gio.File.new_for_path(path).trash(None):
                ok = False
        except GLib.Error:
            ok = False
    return 0 if ok else 1


@contextmanager
def directory(name, parent=None):
    fd = os.open(name, os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=parent)
    try:
        yield fd
    finally:
        os.close(fd)


@contextmanager
def trash_dirs(root):
    # Only use the native Trash location reported by GVfs, never orig-path.
    uid = os.getuid()
    if not root.is_absolute() or ".." in root.parts:
        raise ValueError
    if not (root == Path(GLib.get_user_data_dir()) / "Trash"
            or root.name == f".Trash-{uid}"
            or (root.name == str(uid) and root.parent.name == ".Trash")):
        raise ValueError
    with directory(root) as base, directory("files", base) as files, directory("info", base) as info:
        device = os.fstat(base).st_dev
        ids = [version(os.fstat(fd))[:2] for fd in (files, info)]

        def check():
            # An open directory fd survives a move out of Trash. Recheck
            # every link, including the Trash root, before mutating it.
            for parent, name, fd in ((None, root, base), (base, "files", files), (base, "info", info)):
                st = os.fstat(fd)
                if st.st_uid != uid or st.st_mode & 0o022 or st.st_dev != device:
                    raise ValueError
                if lookup(parent, name) != version(st):
                    raise Changed

        check()
        yield base, files, info, ids, check


def child_check(check, parent, name, folder):
    def attached():
        check()
        if lookup(parent, name) != version(os.fstat(folder)):
            raise Changed
    return attached


def version(st):
    return st.st_dev, st.st_ino, st.st_mode, st.st_ctime_ns, st.st_mtime_ns, st.st_size


def snapshot(trash, count):
    if not 0 < count <= MAX_ITEMS:
        raise ValueError
    remaining = MAX_ITEMS
    linked = set()

    def tree(parent, name, device, depth=0):
        nonlocal remaining
        remaining -= 1
        if remaining < 0 or depth > MAX_DEPTH:
            raise ValueError
        st = os.stat(name, dir_fd=parent, follow_symlinks=False)
        if st.st_dev != device:
            raise ValueError
        # Removing the first of two hard links would change the second
        # entry's ctime and invalidate its confirmation partway through.
        if not stat.S_ISDIR(st.st_mode) and st.st_nlink > 1:
            identity = (st.st_dev, st.st_ino)
            if identity in linked:
                raise ValueError
            linked.add(identity)
        children = []
        if stat.S_ISDIR(st.st_mode):
            with directory(name, parent) as folder, os.scandir(folder) as entries:
                if version(os.fstat(folder)) != version(st):
                    raise Changed
                for entry in entries:
                    children.append(tree(folder, entry.name, device, depth + 1))
        return name, version(st), sorted(children)

    items = {}
    listing = trash.enumerate_children("standard::name,standard::target-uri,unix::device,unix::inode", NOFOLLOW, None)
    try:
        while (item := listing.next_file(None)) is not None:
            uri = item.get_attribute_string("standard::target-uri")
            if not uri or not uri.startswith("file:///") or len(items) >= count:
                raise Changed
            path = Path(Gio.File.new_for_uri(uri).get_path())
            if path.parent.name != "files" or path in items:
                raise ValueError
            with trash_dirs(path.parent.parent) as (_, files, info, ids, check):
                data = tree(files, path.name, os.fstat(files).st_dev)
                if data[1][:2] != (item.get_attribute_uint32("unix::device"), item.get_attribute_uint64("unix::inode")):
                    raise Changed
                meta = os.stat(path.name + ".trashinfo", dir_fd=info, follow_symlinks=False)
                if not stat.S_ISREG(meta.st_mode) or meta.st_nlink != 1 or meta.st_size > MAX_INFO:
                    raise ValueError
                check()
                items[path] = data, version(meta), ids
    finally:
        listing.close(None)
    if len(items) != count:
        raise Changed
    digest = hashlib.sha256()
    for path in sorted(items):
        digest.update(json.dumps([str(path), items[path]], ensure_ascii=True).encode("ascii"))
    return digest.hexdigest(), items


def rename(parent, source, target):
    # Linux RENAME_NOREPLACE. A competing writer must never be overwritten,
    # including when returning a displaced file to its original name.
    if libc.renameat2(parent, os.fsencode(source), parent, os.fsencode(target), RENAME_NOREPLACE):
        raise OSError(ctypes.get_errno(), "Cannot reserve Trash entry")


def same_after_rename(actual, expected):
    # rename changes ctime. Check every other field again so a write
    # through an open descriptor also expires confirmation.
    return actual[:3] == expected[:3] and actual[4:] == expected[4:]


def claim(parent, name, expected, reserved, check):
    # A URI or name can be reused between stat and delete. Hold the inode,
    # rename within Trash, then verify which object the rename actually took.
    fd = os.open(name, os.O_PATH | os.O_NOFOLLOW, dir_fd=parent)
    try:
        if version(os.fstat(fd)) != expected:
            raise Changed
        check()
        rename(parent, name, reserved)
        try:
            actual = version(os.stat(reserved, dir_fd=parent, follow_symlinks=False))
            if not same_after_rename(actual, expected):
                raise Changed
            return actual
        except BaseException:
            check()
            rename(parent, reserved, name)
            raise
    finally:
        os.close(fd)


def read(parent, name, limit):
    fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=parent)
    with os.fdopen(fd, "rb") as stream:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode) or st.st_size > limit or st.st_nlink != 1:
            raise ValueError
        data = stream.read(limit + 1)
        if len(data) != st.st_size or version(os.fstat(fd)) != version(st):
            raise Changed
        return version(st), data


def publish(parent, name, data, check=None):
    temp = ".spacedock-" + secrets.token_hex(16) + ".tmp"
    if check:
        check()
    fd = os.open(temp, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600, dir_fd=parent)
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(data)
            stream.flush()
            os.fsync(fd)
        if check:
            check()
        rename(parent, temp, name)
    except BaseException:
        if check:
            check()
        os.unlink(temp, dir_fd=parent)
        raise
    os.fsync(parent)


def lookup(parent, name):
    try:
        return version(os.stat(name, dir_fd=parent, follow_symlinks=False))
    except FileNotFoundError:
        return None


def unlink_checked(parent, name, expected, check):
    check()
    if lookup(parent, name) != expected:
        raise Changed
    os.unlink(name, dir_fd=parent)


def plan(node):
    name, expected, children = node
    return name, expected, [plan(child) for child in children], ".spacedock-" + secrets.token_hex(16)


def volume_id(base, check=None):
    # A mount's device number can change. Keep a random identifier on the
    # volume, outside files/ and info/, independent of the local journal.
    try:
        _, token = read(base, VOLUME_ID, 32)
    except FileNotFoundError:
        if not check:
            raise Changed
        token = secrets.token_hex(16).encode("ascii")
        publish(base, VOLUME_ID, token, check)
    if not re.fullmatch(rb"[0-9a-f]{32}", token):
        raise Changed
    return token.decode("ascii")


def journal_name(root):
    if root == Path(GLib.get_user_data_dir()) / "Trash":
        return PENDING
    return "trash-pending-" + hashlib.sha256(os.fsencode(root)).hexdigest() + ".json"


def phases(root):
    pending = journal_name(root)
    return pending, pending + ".claimed", pending + ".deleted"


def validate_tree(node, depth=0):
    name, _, children, reserved = node
    if (depth > MAX_DEPTH or name in ("", ".", "..") or "/" in name or "\0" in name
            or not re.fullmatch(r"\.spacedock-[0-9a-f]{32}", reserved)):
        raise ValueError
    for child in children:
        validate_tree(child, depth + 1)


def restore(parent, node, device, check, top=False):
    # An interrupted recovery or a manual rename may already have put
    # a directory back. Check its children under either name, bottom-up.
    name, expected, children, reserved = node
    identity = device, expected[1]
    actual = lookup(parent, reserved)
    location = reserved
    if actual is None:
        location = name
        actual = lookup(parent, name)
        if actual is None or actual[:2] != identity:
            return None
    if actual[:2] != identity:
        raise Changed
    if children:
        with directory(location, parent) as folder:
            if version(os.fstat(folder))[:2] != identity:
                raise Changed
            attached = child_check(check, parent, location, folder)
            for child in children:
                restore(folder, child, device, attached)
            attached()
    if not top and location == reserved:
        check()
        try:
            rename(parent, reserved, name)
        except FileExistsError:
            # Nested files have no .trashinfo of their own. Keep the
            # original name recognisable without replacing a new child.
            suffix = ".recovered-" + reserved[-12:]
            alternate = name + suffix if len(os.fsencode(name + suffix)) <= 255 else suffix[1:]
            check()
            rename(parent, reserved, alternate)
    return location


def repair(state, record):
    # Never resume data removal. Only a recorded successful unlink/rmdir
    # authorizes cleanup of the restore record. Missing names alone do not.
    record_version, raw = read(state, record, MAX_LOG)
    root, ids, node, meta, backup, *tokens = json.loads(raw)
    root = Path(root)
    if record not in phases(root):
        raise Changed
    validate_tree(node)
    backup = bytes.fromhex(backup)
    if not isinstance(meta, list) or len(backup) != meta[-1] or len(backup) > MAX_INFO:
        raise Changed
    name, expected, _, reserved = node
    original, staged = name + ".trashinfo", reserved + ".trashinfo"
    with trash_dirs(root) as (base, files, info, current_ids, check):
        if tokens:
            if tokens != [volume_id(base)] or [x[1] for x in ids] != [x[1] for x in current_ids]:
                raise Changed
        elif record != journal_name(root) or ids != [list(x) for x in current_ids]:
            # Older records lack both a stable ID and a deletion receipt.
            raise Changed
        device = current_ids[0][0]
        meta = (device, *meta[1:])
        current = lookup(info, original)
        free = lookup(files, name) is None
        staged_meta = lookup(info, staged)
        if record.endswith(".deleted"):
            if lookup(files, reserved) is not None:
                raise Changed
            if free and current == meta and staged_meta is None:
                claim(info, original, meta, staged, check)
            if lookup(info, staged) is not None:
                actual, data = read(info, staged, MAX_INFO)
                if not same_after_rename(actual, meta) or data != backup:
                    raise Changed
                unlink_checked(info, staged, actual, check)
        else:
            location = restore(files, node, device, check, top=True)
            recovered = reserved + ".recovered"
            destination = recovered + ".trashinfo"
            prepared = lookup(info, destination) is not None
            if location is None:
                if lookup(files, recovered) is not None:
                    location = recovered  # Interrupted after the collision rename.
                elif record.endswith(".claimed") and staged_meta is None and not prepared:
                    # The item may have left Trash or been unlinked. Keep
                    # the journal and leave all Trash metadata untouched.
                    archive = f"trash-unresolved-{reserved[-32:]}.json"
                    claim(state, record, record_version, archive, check)
                    os.fsync(state)
                    return
                else:
                    raise Changed
            elif location == name:
                if current is None:
                    publish(info, original, backup, check)
                elif read(info, original, MAX_INFO)[1] != backup:
                    raise Changed
            elif staged_meta is not None:
                # Another recovery attempt may have completed the pair.
                if read(info, staged, MAX_INFO)[1] != backup:
                    raise Changed
            elif (not prepared and free and
                  (current in (None, meta) or
                   (stat.S_ISREG(current[2]) and read(info, original, MAX_INFO)[1] == backup))):
                if current is None:
                    publish(info, original, backup, check)
                check()
                rename(files, reserved, name)
                location = name
            else:
                # GVfs reads metadata when it first sees a name in files/.
                # Prepare a fresh pair in that order. Both names can be
                # derived again if recovery itself is interrupted.
                if lookup(files, recovered) is not None:
                    raise Changed
                if not prepared:
                    if current == meta:
                        claim(info, original, meta, destination, check)
                    else:
                        publish(info, destination, backup, check)
                if read(info, destination, MAX_INFO)[1] != backup:
                    raise Changed
                actual = lookup(files, reserved)
                if actual is None or actual[:2] != (device, expected[1]):
                    raise Changed
                claim(files, reserved, actual, recovered, check)
                location = recovered
            actual = lookup(files, location)
            if actual is None or actual[:2] != (device, expected[1]):
                raise Changed
            if read(info, location + ".trashinfo", MAX_INFO)[1] != backup:
                raise Changed
        check()
    os.unlink(record, dir_fd=state)


def recover(state):
    # A disconnected drive should not prevent recovery on another volume.
    failure = None
    for name in os.listdir(state):
        if not re.fullmatch(r"trash-pending(-[0-9a-f]{64})?\.json(\.claimed|\.deleted)?", name):
            continue
        try:
            repair(state, name)
        except (Changed, OSError, ValueError, TypeError, IndexError, AttributeError) as error:
            failure = error
    if failure:
        raise failure


@contextmanager
def journal():
    # GVfs may not list a displaced item (even the count may be zero).
    path = Path(GLib.get_user_data_dir()) / "spacedock"
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    with directory(path) as state:
        st = os.fstat(state)
        if st.st_uid != os.getuid() or st.st_mode & 0o077:
            raise ValueError
        fcntl.flock(state, fcntl.LOCK_EX | fcntl.LOCK_NB)
        # Migrate an older single journal for a mounted drive, even offline.
        if lookup(state, PENDING) is not None:
            _, raw = read(state, PENDING, MAX_LOG)
            key = journal_name(Path(json.loads(raw)[0]))
            if key != PENDING:
                rename(state, PENDING, key)
                os.fsync(state)
        yield state


def checked_snapshot(state, trash, count):
    digest, items = snapshot(trash, count)
    # Check every listed volume before touching the first one. Unlisted
    # volumes are only accessed by the independent recovery pass.
    for root in {path.parent.parent for path in items}:
        if any(lookup(state, record) is not None for record in phases(root)):
            raise Changed
    return digest, items


def remove(parent, node, progress, check, advance=None):
    if cancelled:
        raise InterruptedError
    name, expected, children, reserved = node
    claimed = claim(parent, name, expected, reserved, check)
    # Keep an unfinished tree in active recovery if it is moved away
    # while deleting a child. Only the final unlink/rmdir may be orphaned.
    if advance and not children:
        advance(".claimed")
    if cancelled:
        raise InterruptedError
    if stat.S_ISDIR(expected[2]):
        with directory(reserved, parent) as folder:
            if version(os.fstat(folder)) != claimed:
                raise Changed
            attached = child_check(check, parent, reserved, folder)
            for child in children:
                remove(folder, child, progress, attached)
            attached()
            if advance and children:
                advance(".claimed")
                attached()
            if cancelled:
                raise InterruptedError
            # A late addition leaves a non-empty directory, never a new target.
            os.rmdir(reserved, dir_fd=parent)
    else:
        unlink_checked(parent, reserved, claimed, check)
    try:
        if advance:
            os.fsync(parent)
            advance(".deleted")
    finally:
        # Report even if recording a completed removal failed.
        progress()


def size(node):
    return 1 + sum(size(child) for child in node[2])


def empty(trash, count, confirmed, report=None):
    with journal() as state:
        digest, items = checked_snapshot(state, trash, count)
        if digest != confirmed:
            raise Changed
        total = sum(size(node) for node, _, _ in items.values())
        deleted = 0

        def progress():
            nonlocal deleted
            deleted += 1
            if report:
                report(deleted, total)

        for path, (node, meta, expected_ids) in items.items():
            root = path.parent.parent
            with trash_dirs(root) as (base, files, info, ids, check):
                original = path.name + ".trashinfo"
                actual, data = read(info, original, MAX_INFO)
                if ids != expected_ids or actual != meta:
                    raise Changed
                # Record the full chain and an exact backup of the restore
                # record before the first rename. Never parse its Path.
                tree = plan(node)
                token = volume_id(base, check)
                raw = json.dumps([str(root), ids, tree, meta, data.hex(), token]).encode("ascii")
                if len(raw) > MAX_LOG:
                    raise ValueError
                record = pending = journal_name(root)
                publish(state, record, raw)

                def advance(phase):
                    nonlocal record
                    rename(state, record, pending + phase)
                    record = pending + phase
                    os.fsync(state)

                try:
                    if lookup(info, original) != meta:
                        raise Changed
                    remove(files, tree, progress, check, advance)
                    staged = tree[3] + ".trashinfo"
                    claimed = claim(info, original, meta, staged, check)
                    unlink_checked(info, staged, claimed, check)
                except BaseException:
                    repair(state, record)
                    raise
                os.unlink(record, dir_fd=state)


def main(args):
    action = args[0]
    if action in ("recover", "snapshot"):
        with journal() as state:
            if action == "recover":
                recover(state)
            else:
                print(checked_snapshot(state, Gio.File.new_for_uri("trash:///"), int(args[1]))[0])
        return 0
    line = sys.stdin.buffer.readline(MAX_INPUT + 1)
    if len(line) > MAX_INPUT or not line.endswith(b"\n"):
        raise ValueError
    if action == "move":
        return move(json.loads(line))
    if action == "empty":
        signal.signal(signal.SIGTERM, cancel)
        deleted = 0

        def report(done, total):
            nonlocal deleted
            deleted = done
            print(done, total, flush=True)

        try:
            empty(Gio.File.new_for_uri("trash:///"), int(args[1]), line.strip().decode("ascii"), report)
        except (Changed, GLib.Error, OSError, TypeError, ValueError, AttributeError, IndexError):
            if deleted:
                return 3
            raise
        return 0
    raise ValueError


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except (Changed, FileNotFoundError):
        sys.exit(2)
    except (GLib.Error, OSError, TypeError, ValueError, AttributeError, IndexError):
        sys.exit(1)
