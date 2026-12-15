#!/usr/bin/env python3
"""Move local paths to Trash or verify and remove a bounded GVfs snapshot."""

from contextlib import contextmanager
import ctypes
import hashlib
import json
import os
from pathlib import Path
import secrets
import signal
import stat
import sys

from gi.repository import Gio, GLib


MAX_ITEMS = 4096           # Also bound the contents of trashed directories.
MAX_DEPTH = 32
MAX_INPUT = 2 * 1024 * 1024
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
    home = (Path(GLib.get_user_data_dir()) / "Trash").resolve()
    reserved = {".Trash", f".Trash-{os.getuid()}"}
    for path in paths:
        entry = Path(path)
        src = entry.parent.resolve() / entry.name
        if (src.is_relative_to(home) or home.is_relative_to(src)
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
    if not (root == Path(GLib.get_user_data_dir()) / "Trash"
            or root.name == f".Trash-{uid}"
            or (root.name == str(uid) and root.parent.name == ".Trash")):
        raise ValueError
    with directory(root) as base, directory("files", base) as files, directory("info", base) as info:
        for fd in (base, files, info):
            st = os.fstat(fd)
            if st.st_uid != uid or st.st_mode & 0o022:
                raise ValueError
        yield files, info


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
            with trash_dirs(path.parent.parent) as (files, info):
                data = tree(files, path.name, os.fstat(files).st_dev)
                if data[1][:2] != (item.get_attribute_uint32("unix::device"), item.get_attribute_uint64("unix::inode")):
                    raise Changed
                meta = os.stat(path.name + ".trashinfo", dir_fd=info, follow_symlinks=False)
                if not stat.S_ISREG(meta.st_mode):
                    raise ValueError
                items[path] = data, version(meta)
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


@contextmanager
def claim(parent, name, expected, reserved):
    # A URI or name can be reused between stat and delete. Hold the inode,
    # rename within Trash, then verify which object the rename actually took.
    fd = os.open(name, os.O_PATH | os.O_NOFOLLOW, dir_fd=parent)
    try:
        if version(os.fstat(fd)) != expected:
            raise Changed
        rename(parent, name, reserved)
        try:
            # rename changes ctime. Check every other field again so a
            # write through an open descriptor also expires confirmation.
            actual = version(os.stat(reserved, dir_fd=parent, follow_symlinks=False))
            if actual[:3] != expected[:3] or actual[4:] != expected[4:]:
                raise Changed
            yield
        except BaseException:
            rename(parent, reserved, name)
            raise
    finally:
        os.close(fd)


def remove(parent, node, info=None):
    if cancelled:
        raise InterruptedError
    name, expected, children = node
    reserved = ".spacedock-" + secrets.token_hex(16)
    with claim(parent, name, expected, reserved):
        if stat.S_ISDIR(expected[2]):
            with directory(reserved, parent) as folder:
                for child in children:
                    remove(folder, child)
            # A late addition leaves a non-empty directory, never a new target.
            os.rmdir(reserved, dir_fd=parent)
        else:
            os.unlink(reserved, dir_fd=parent)
    if info:
        folder, meta = info
        with claim(folder, name + ".trashinfo", meta, reserved + ".trashinfo"):
            os.unlink(reserved + ".trashinfo", dir_fd=folder)


def empty(trash, count, confirmed):
    digest, items = snapshot(trash, count)
    if digest != confirmed:
        raise Changed
    for path, (node, meta) in items.items():
        with trash_dirs(path.parent.parent) as (files, info):
            if version(os.stat(path.name + ".trashinfo", dir_fd=info, follow_symlinks=False)) != meta:
                raise Changed
            remove(files, node, (info, meta))


def main(args):
    action = args[0]
    if action == "snapshot":
        print(snapshot(Gio.File.new_for_uri("trash:///"), int(args[1]))[0])
        return 0
    line = sys.stdin.buffer.readline(MAX_INPUT + 1)
    if len(line) > MAX_INPUT or not line.endswith(b"\n"):
        raise ValueError
    if action == "move":
        return move(json.loads(line))
    if action == "empty":
        signal.signal(signal.SIGTERM, cancel)
        empty(Gio.File.new_for_uri("trash:///"), int(args[1]), line.strip().decode("ascii"))
        return 0
    raise ValueError


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except (Changed, FileNotFoundError):
        sys.exit(2)
    except (GLib.Error, OSError, TypeError, ValueError, AttributeError, IndexError):
        sys.exit(1)
