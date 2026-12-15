#!/usr/bin/env python3
"""Read one directory for a stack or popup. Only the best K entries cross into QML."""

import heapq
import json
import locale
import os
import re
import stat
import sys
import time
import unicodedata

from previews import cached_thumbnail, version

MAX_SCAN = 20_000             # Includes hidden entries and failed stats.
MAX_BYTES = 128 * 1024        # ASCII JSON, including escaped control characters.
SCAN_SECONDS = 0.8            # The caller also sets a hard timeout for stalled I/O.
DIGITS = re.compile(r"(\d+)")

try:
    locale.setlocale(locale.LC_COLLATE, "")
except locale.Error:
    pass  # Keep the C locale if the configured locale isn't installed.


def natural(name):
    folded = unicodedata.normalize("NFC", name.casefold())
    return [int(s) if i % 2 else locale.strxfrm(s) for i, s in enumerate(DIGITS.split(folded))], name


def birth_time():
    """Linux exposes birth time via statx even when Python's stat lacks it."""
    import ctypes
    import struct

    statx = getattr(ctypes.CDLL(None), "statx", None)
    if statx is None:
        return lambda path, st: getattr(st, "st_birthtime_ns", st.st_mtime_ns)

    # linux/stat.h: struct statx is 256 bytes. stx_mask is at 0, stx_btime at 0x50.
    buf = ctypes.create_string_buffer(256)
    AT_FDCWD, STATX_BTIME = -100, 0x800

    def created(path, st):
        if statx(AT_FDCWD, os.fsencode(path), 0, STATX_BTIME, buf) == 0:
            if struct.unpack_from("=I", buf)[0] & STATX_BTIME:
                sec, ns = struct.unpack_from("=qI", buf, 0x50)
                if sec > 0 or (sec == 0 and ns):
                    return sec * 1_000_000_000 + ns
        return st.st_mtime_ns

    return created


def listing(folder, sort, limit):
    result = dict(count=0, failed=False, partial=False, items=[])
    if not os.path.isabs(folder):
        result["failed"] = True
        return result

    folder = folder.rstrip("/") or "/"
    deadline = time.monotonic() + SCAN_SECONDS
    created = birth_time() if sort == "created" else None

    by_date = sort not in ("name", "kind")

    def candidates():
        with os.scandir(folder) as scan:
            for index, entry in enumerate(scan):
                if index >= MAX_SCAN or time.monotonic() >= deadline:
                    result["partial"] = True
                    break
                name = entry.name
                if name.startswith("."):
                    continue
                try:
                    # Qt cannot round-trip surrogate-escaped bytes. Never open a
                    # different file by replacing them with a display character.
                    name.encode("utf-8")
                    link = entry.is_symlink()
                    # By name/kind, defer most metadata reads to the bounded
                    # result. Still check links so broken targets don't count.
                    st = entry.stat() if by_date or link else None
                    if sort == "kind":
                        directory = entry.is_dir()
                except (OSError, UnicodeError):
                    result["partial"] = True
                    continue
                if sort == "kind":
                    ext = "" if directory else os.path.splitext(name)[1].lower().lstrip(".")
                    order = (not directory, locale.strxfrm(ext))
                elif sort == "name":
                    order = 0
                elif sort == "modified":
                    order = -st.st_mtime_ns
                elif sort == "created":
                    order = -created(entry.path, st)
                else:
                    # Moving a file into a directory changes its inode change time.
                    order = -(st.st_ctime_ns or st.st_mtime_ns)
                result["count"] += 1
                yield order, natural(name), index, entry, link, st

    try:
        # Keep the heap bounded even if the directory is much larger than the popup.
        top = heapq.nsmallest(limit, candidates())
    except OSError:
        result.update(count=0, failed=True)
        return result

    # Reserve room for the envelope and commas. Never cut a JSON record in half.
    remaining = MAX_BYTES - 128
    for _, _, _, entry, link, st in top:
        try:
            st = st or entry.stat()
        except OSError:
            result["partial"] = True
            result["count"] -= 1
            continue
        path = entry.path
        item = dict(name=entry.name, dir=stat.S_ISDIR(st.st_mode), size=st.st_size)
        if not link and stat.S_ISREG(st.st_mode):
            item["key"] = version(path, st)
            if time.monotonic() < deadline:
                thumb = cached_thumbnail(path, st, item["key"])
                if thumb:
                    item["thumb"] = thumb
        remaining -= len(encode(item)) + 1
        if remaining < 0:
            result["partial"] = True
            break
        result["items"].append(item)
    return result


def encode(value):
    return json.dumps(value, separators=(",", ":"), ensure_ascii=True)


if __name__ == "__main__":
    folder, sort, limit = sys.argv[1:]
    print(encode(listing(folder, sort, 3 if limit == "3" else 120)))
