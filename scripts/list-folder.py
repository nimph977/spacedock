#!/usr/bin/env python3
"""Read one directory for a stack or popup. Only the best K entries cross into QML."""

import _json
import _operator
import _stat
import posix
import sys
import time

MAX_SCAN = 20_000             # Includes hidden entries and failed stats.
MAX_BYTES = 128 * 1024        # ASCII JSON, including escaped control characters.
SCAN_SECONDS = 0.8            # The caller also sets a hard timeout for stalled I/O.

_S_ISDIR = _stat.S_ISDIR
_S_ISREG = _stat.S_ISREG
_ENC_STR = _json.encode_basestring_ascii
_ITEM0 = _operator.itemgetter(0)
_D20 = str.maketrans("123456789", "000000000")
_C_LOCALES = frozenset(("", "C", "POSIX", "C.UTF-8", "C.utf8"))
_TIERS = ("large", "normal", "x-large", "xx-large")


def _env(name):
    val = posix.environ.get(name)
    return val.decode("utf-8", "surrogateescape") if val else ""


def _collate_xfrm():
    loc = _env(b"LC_ALL") or _env(b"LC_COLLATE") or _env(b"LANG")
    if loc in _C_LOCALES:
        return None
    import locale
    try:
        actual = locale.setlocale(locale.LC_COLLATE, "")
    except locale.Error:
        return None
    return None if actual in _C_LOCALES else locale.strxfrm


def _make_xcache(xfrm):
    if xfrm is None:
        return None
    cache = {}

    def cached(s):
        v = cache.get(s)
        if v is None:
            v = cache[s] = xfrm(s)
        return v

    return cached


def _natural_key(name, xcache=None, uni=None):
    if name.isascii():
        s = name.lower()
    else:
        if uni is None:
            import unicodedata as uni
        s = uni.normalize("NFC", name.casefold())
    m = s.translate(_D20)
    p = m.find("0")
    if p < 0:
        return (xcache(s) if xcache else s,), name
    parts = []
    pos = 0
    while p >= 0:
        seg = s[pos:p]
        parts.append(xcache(seg) if xcache else seg)
        tail = m[p:]
        rem = tail.lstrip("0")
        q = p + len(tail) - len(rem)
        parts.append(int(s[p:q]))
        pos = q
        p = m.find("0", pos)
    if pos < len(s):
        seg = s[pos:]
        parts.append(xcache(seg) if xcache else seg)
    return tuple(parts), name


def _birth_time():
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
        if statx(AT_FDCWD, path.encode("utf-8", "surrogateescape"), 0, STATX_BTIME, buf) == 0:
            if struct.unpack_from("=I", buf)[0] & STATX_BTIME:
                sec, ns = struct.unpack_from("=qI", buf, 0x50)
                if sec > 0 or (sec == 0 and ns):
                    return sec * 1_000_000_000 + ns
        return st.st_mtime_ns

    return created


def _has_entries(path):
    try:
        with posix.scandir(path) as sc:
            return next(sc, None) is not None
    except OSError:
        return False


def _thumb_checker():
    """Return a cached_thumbnail callable only when a cache dir has entries."""
    cache = _env(b"XDG_CACHE_HOME")
    if not cache.startswith("/"):
        home = _env(b"HOME")
        cache = (home.rstrip("/") + "/.cache") if home else "/.cache"
    cache = cache.rstrip("/") or "/"
    has_local = _has_entries(cache + "/spacedock/thumbs")
    desktop = cache + "/thumbnails"
    tiers = tuple(t for t in _TIERS if _has_entries(desktop + "/" + t))
    if not has_local and not tiers:
        return None
    script_dir = __file__.rsplit("/", 1)[0] if "/" in __file__ else "."
    if script_dir not in sys.path:
        sys.path.insert(0, script_dir)
    import previews
    return lambda path, st, key: previews.cached_thumbnail(path, st, key, tiers=tiers, check_local=has_local)


def _encode_item(item):
    parts = [
        '{"name":', _ENC_STR(item["name"]),
        ',"dir":', "true" if item["dir"] else "false",
        ',"size":', str(item["size"]),
    ]
    if "key" in item:
        parts.extend((',"key":"', item["key"], '"'))
    if "thumb" in item:
        parts.extend((',"thumb":', _ENC_STR(item["thumb"])))
    parts.append("}")
    return "".join(parts)


def encode(result):
    return (
        '{"count":' + str(result["count"])
        + ',"failed":' + ("true" if result["failed"] else "false")
        + ',"partial":' + ("true" if result["partial"] else "false")
        + ',"items":[' + ",".join(_encode_item(it) for it in result["items"]) + "]}"
    )


def listing(folder, sort, limit):
    result = dict(count=0, failed=False, partial=False, items=[])
    if not folder.startswith("/"):
        result["failed"] = True
        return result

    folder = folder.rstrip("/") or "/"
    monotonic = time.monotonic
    deadline = monotonic() + SCAN_SECONDS
    by_date = sort not in ("name", "kind")
    created = _birth_time() if sort == "created" else None
    rows = []
    names = []
    kinds = [] if sort == "kind" else None
    count = 0
    partial = False

    try:
        with posix.scandir(folder) as scan:
            for index, entry in enumerate(scan):
                if index >= MAX_SCAN or ((index & 127) == 0 and monotonic() >= deadline):
                    partial = True
                    break
                name = entry.name
                if name[0] == ".":
                    continue
                try:
                    # Qt cannot round-trip surrogate-escaped bytes. Never open a
                    # different file by replacing them with a display character.
                    if not name.isascii():
                        name.encode("utf-8")
                    link = entry.is_symlink()
                    # By name/kind, defer most metadata reads to the bounded
                    # result. Still check links so broken targets don't count.
                    st = entry.stat() if by_date or link else None
                    if kinds is not None:
                        directory = entry.is_dir()
                except (OSError, UnicodeError):
                    partial = True
                    continue
                if by_date:
                    ts = (-st.st_mtime_ns if sort == "modified"
                          else -created(entry.path, st) if sort == "created"
                          else -(st.st_ctime_ns or st.st_mtime_ns))
                    rows.append((ts, entry, link, st))
                else:
                    rows.append((entry, link, st))
                    names.append(name)
                    if kinds is not None:
                        dot = name.rfind(".")
                        ext = "" if directory or dot <= 0 else name[dot + 1:].lower()
                        kinds.append((not directory, ext))
                count += 1
    except OSError:
        result["failed"] = True
        return result

    result["count"] = count
    result["partial"] = partial
    if not rows:
        return result

    if by_date:
        rows.sort(key=_ITEM0)
        end = min(limit, count)
        if end < count:
            cut = rows[end - 1][0]
            while end < count and rows[end][0] == cut:
                end += 1
        head = rows[:end]
        if end > 1 and any(head[i][0] == head[i - 1][0] for i in range(1, end)):
            xcache = _make_xcache(_collate_xfrm())
            uni = None
            if any(not r[1].name.isascii() for r in head):
                import unicodedata as uni
            head.sort(key=lambda r: (r[0], _natural_key(r[1].name, xcache, uni)))
        top = [(r[1], r[2], r[3]) for r in head[:limit]]
    elif kinds is not None:
        xcache = _make_xcache(_collate_xfrm())
        if xcache is None:
            order = [(kinds[i], i) for i in range(count)]
        else:
            order = [((kinds[i][0], xcache(kinds[i][1])), i) for i in range(count)]
        order.sort(key=_ITEM0)
        end = min(limit, count)
        if end < count:
            cut = order[end - 1][0]
            while end < count and order[end][0] == cut:
                end += 1
        head = order[:end]
        uni = None
        if any(not names[i].isascii() for _, i in head):
            import unicodedata as uni
        head.sort(key=lambda r: (r[0], _natural_key(names[r[1]], xcache, uni)))
        top = [rows[r[1]] for r in head[:limit]]
    else:
        xcache = _make_xcache(_collate_xfrm())
        joined = "\0".join(names)
        if joined.isascii():
            lows = joined.lower().split("\0")
            masks = joined.translate(_D20).split("\0")
            # Coarse monotonic key (prefix, first_num): strictly ordered with
            # full natural sort, so exact multi-part keys are needed only on ties.
            stage1 = []
            append = stage1.append
            if xcache is None:
                for i in range(count):
                    s = lows[i]
                    m = masks[i]
                    p = m.find("0")
                    if p < 0:
                        append((s, -1, i))
                    else:
                        tail = m[p:]
                        append((s[:p], int(s[p:p + len(tail) - len(tail.lstrip("0"))]), i))
            else:
                for i in range(count):
                    s = lows[i]
                    m = masks[i]
                    p = m.find("0")
                    if p < 0:
                        append((xcache(s), -1, i))
                    else:
                        tail = m[p:]
                        append((xcache(s[:p]), int(s[p:p + len(tail) - len(tail.lstrip("0"))]), i))
            stage1.sort()
            end = min(limit, count)
            if end < count:
                c0, c1 = stage1[end - 1][0], stage1[end - 1][1]
                while end < count and stage1[end][0] == c0 and stage1[end][1] == c1:
                    end += 1
            head = stage1[:end]
            if end > 1 and any(head[i][0] == head[i - 1][0] and head[i][1] == head[i - 1][1] for i in range(1, end)):
                head.sort(key=lambda r: _natural_key(names[r[2]], xcache))
            top = [rows[r[2]] for r in head[:limit]]
        else:
            import unicodedata as uni
            order = sorted(range(count), key=lambda i: _natural_key(names[i], xcache, uni))
            top = [rows[i] for i in order[:limit]]

    sha256 = None
    thumb_fn = None
    thumb_checked = False
    # Reserve room for the envelope and commas. Never cut a JSON record in half.
    remaining = MAX_BYTES - 128
    items = result["items"]
    for entry, link, st in top:
        try:
            st = st or entry.stat()
        except OSError:
            result["partial"] = True
            result["count"] -= 1
            continue
        mode = st.st_mode
        item = dict(name=entry.name, dir=_S_ISDIR(mode), size=st.st_size)
        if not link and _S_ISREG(mode):
            if sha256 is None:
                try:
                    from _sha2 import sha256
                except ImportError:
                    from hashlib import sha256
            path = entry.path
            stamp = (st.st_dev, st.st_ino, st.st_mtime_ns, st.st_ctime_ns, st.st_size)
            key = sha256(path.encode("utf-8", "surrogateescape") + repr(stamp).encode()).hexdigest()[:32]
            item["key"] = key
            if not thumb_checked:
                thumb_checked = True
                thumb_fn = _thumb_checker()
            if thumb_fn is not None and monotonic() < deadline:
                thumb = thumb_fn(path, st, key)
                if thumb:
                    item["thumb"] = thumb
        remaining -= len(_encode_item(item)) + 1
        if remaining < 0:
            result["partial"] = True
            break
        items.append(item)
    return result


if __name__ == "__main__":
    folder, sort, limit = sys.argv[1:]
    sys.stdout.write(encode(listing(folder, sort, 3 if limit == "3" else 120)) + "\n")
