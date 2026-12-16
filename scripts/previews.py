#!/usr/bin/env python3
"""Check desktop thumbnails and make bounded local previews outside the shell."""

import hashlib
import os
import stat
import struct
import sys
import time

CACHE = os.environ.get("XDG_CACHE_HOME", "")
if not os.path.isabs(CACHE):
    CACHE = os.path.expanduser("~/.cache")
THUMBS = os.path.join(CACHE, "spacedock", "thumbs")
THUMB_TIERS = ("large", "normal", "x-large", "xx-large")
PNG = b"\x89PNG\r\n\x1a\n"
MIB = 1024 * 1024
LIMITS = {"image": 32 * MIB, "video": 512 * MIB, "text": 8 * MIB}
DAY = 86400
_quote = None


def _uri_quote(path):
    global _quote
    if _quote is None:
        from urllib.parse import quote
        _quote = quote
    return _quote(path, safe="/!$&'()*+,=:@")


def version(path, st):
    """Include nanoseconds and identity so replacing a file invalidates its preview."""
    stamp = (st.st_dev, st.st_ino, st.st_mtime_ns, st.st_ctime_ns, st.st_size)
    return hashlib.sha256(os.fsencode(path) + repr(stamp).encode()).hexdigest()[:32]


def safe_open(path, flags):
    return os.open(path, flags | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_NOCTTY, 0o600)


def valid_png(path, source=None, uri=None):
    """Bound dimensions and read only small metadata chunks, skipping pixel data."""
    try:
        st = os.lstat(path)
        if not stat.S_ISREG(st.st_mode) or not 0 < st.st_size <= 6 * MIB:
            return False
        with open(path, "rb", opener=safe_open, buffering=0) as f:
            st = os.fstat(f.fileno())
            if not stat.S_ISREG(st.st_mode) or st.st_size > 6 * MIB:
                return False
            if f.read(16) != PNG + b"\0\0\0\rIHDR":
                return False
            w, h = struct.unpack(">II", f.read(8))
            if not (0 < w <= 1024 and 0 < h <= 1024):
                return False
            # Thumb::MTime only records seconds. A rewrite or replacement
            # can preserve the size and even restore the exact old mtime.
            if source is not None and st.st_mtime_ns < max(source.st_mtime_ns, source.st_ctime_ns):
                return False
            f.seek(33)
            metadata = {}
            budget = 8192
            pixels = False
            # Encoders commonly split IDAT into 8 KiB chunks. A full-size
            # Quick Look PNG can need hundreds of those.
            for _ in range(1024):
                length, kind = struct.unpack(">I4s", f.read(8))
                if length > st.st_size - f.tell() - 4:
                    return False
                if kind == b"IEND":
                    if not pixels or length:
                        return False
                    if source is None:
                        return True
                    size = str(source.st_size).encode()
                    return (metadata.get(b"Thumb::URI") == uri
                            and metadata.get(b"Thumb::MTime") == str(source.st_mtime_ns // 10**9).encode()
                            and metadata.get(b"Thumb::Size", size) == size)
                if kind == b"tEXt" and length <= budget:
                    budget -= length
                    key, _, value = f.read(length).partition(b"\0")
                    metadata[key] = value
                    f.seek(4, 1)
                else:
                    pixels |= kind == b"IDAT" and length > 0
                    f.seek(length + 4, 1)
    except (OSError, struct.error):
        pass
    return False


def cached_thumbnail(path, st, key, tiers=THUMB_TIERS, check_local=True):
    if check_local and valid_png(os.path.join(THUMBS, key + ".png")):
        return "local" if os.access(path, os.R_OK) else ""
    if not tiers:
        return ""
    # GIO's escaped local file URI. A matching filename alone says nothing
    # about the source's freshness or whether the PNG still belongs to it.
    uri = ("file://" + _uri_quote(path)).encode()
    name = hashlib.md5(uri, usedforsecurity=False).hexdigest() + ".png"
    for size in tiers:
        relative = size + "/" + name
        if valid_png(os.path.join(CACHE, "thumbnails", relative), st, uri):
            return relative if os.access(path, os.R_OK) else ""
    return ""


def prepare_cache():
    os.umask(0o077)
    for path in (os.path.dirname(THUMBS), THUMBS):
        os.makedirs(path, mode=0o700, exist_ok=True)
        st = os.lstat(path)
        if not stat.S_ISDIR(st.st_mode) or st.st_uid != os.getuid() or st.st_mode & 0o022:
            raise OSError("Unsafe thumbnail directory")
    os.chdir(THUMBS)

    # Amortize cleanup. Larger Quick Look images only stay for a day.
    now = time.time()
    try:
        if os.path.exists(".pruned") and now - os.lstat(".pruned").st_mtime < DAY:
            return
        with open(".pruned", "ab", opener=safe_open) as stamp:
            os.utime(stamp.fileno())
        import re
        with os.scandir(".") as entries:
            for entry in entries:
                if time.time() - now > 0.1:
                    break
                if not re.fullmatch(r"(?:look-)?[a-f0-9]{32}\.(?:png|fail)|\.tmp-[\w-]+\.png", entry.name):
                    continue
                age = DAY if entry.name.startswith(("look-", ".")) else 60 * DAY
                if entry.is_file(follow_symlinks=False) and entry.stat().st_mtime < now - age:
                    os.unlink(entry.name)
    except OSError:
        pass


class SourceChanged(Exception):
    pass


def check_source(path, key, f=None):
    """The open file and the current name must still identify the listed version."""
    try:
        st = os.lstat(path)
    except (FileNotFoundError, NotADirectoryError):
        raise SourceChanged from None
    if not stat.S_ISREG(st.st_mode) or version(path, st) != key:
        raise SourceChanged
    if f is not None and version(path, os.fstat(f.fileno())) != key:
        raise SourceChanged
    return st


def render(f, kind, output, size, path, key):
    import subprocess
    import tempfile

    # Never feed a user-controlled path (including libvips' [arguments]) to a decoder.
    # Restrict video probing to local media containers, excluding playlists.
    if kind == "video":
        head = f.read(16)
        f.seek(0)
        if not (head.startswith(b"\x1aE\xdf\xa3") or head[4:8] in (b"ftyp", b"moov", b"mdat")
                or (head.startswith(b"RIFF") and head[8:12] == b"AVI ")):
            return False
    source = "/proc/self/fd/" + str(f.fileno())
    handle, tmp = tempfile.mkstemp(suffix=".png", prefix=".tmp-", dir=".")
    os.close(handle)
    try:
        target = "/proc/self/cwd/" + os.path.basename(tmp)
        if kind == "video":
            cmd = ["ffmpegthumbnailer", "-i", source, "-o", target, "-s", str(size), "-c", "png"]
        else:
            cmd = ["vipsthumbnail", source, "--size", f"{size}x{size}>", "-o", target + "[strip]"]
        proc = subprocess.run(cmd, pass_fds=(f.fileno(),), timeout=2, stdin=subprocess.DEVNULL,
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if proc.returncode == 0 and valid_png(tmp):
            check_source(path, key, f)
            os.replace(tmp, output)
            return True
    except (OSError, subprocess.TimeoutExpired):
        pass
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)
    return False


def preview(folder, name, key, kind, look):
    if not name or "/" in name or name.startswith(".") or kind not in LIMITS:
        return
    path = os.path.join(folder, name)
    try:
        if check_source(path, key).st_size > LIMITS[kind]:
            return
        try:
            source = open(path, "rb", opener=safe_open)
        except OSError:
            # A rename or symlink swap can race the no-follow open.
            check_source(path, key)
            return
        with source as f:
            check_source(path, key, f)
            if kind == "text":
                if look:
                    import json
                    data = f.read(32768)
                    payload = None if b"\0" in data else json.dumps({"text": data.decode("utf-8", "replace")})
                    check_source(path, key, f)
                    if payload is not None:
                        print(payload)
                return
            base = ("look-" if look else "") + key
            output, fail = base + ".png", base + ".fail"
            if not valid_png(output):
                if os.path.exists(fail) and time.time() - os.lstat(fail).st_mtime < DAY:
                    return
                if not render(f, kind, output, 1024 if look else 256, path, key):
                    check_source(path, key, f)
                    with open(fail, "ab", opener=safe_open) as stamp:
                        os.utime(stamp.fileno())
                    return
            check_source(path, key, f)
            print(key, flush=True)
    except SourceChanged:
        # Distinguish a changed source from an unsupported file or decoder
        # failure. Only a changed version needs a directory rescan.
        print("stale", flush=True)
    except OSError:
        return


def preview_batch(folder, args, look, seconds=10):
    deadline = time.monotonic() + seconds
    for i in range(0, min(len(args), 3 if look else 3 * 120), 3):
        if i and time.monotonic() >= deadline:
            # Resume at the next source, even if some decoders failed.
            print("more", args[i + 1], flush=True)
            break
        if not look and len(args) > 3:
            # The outer timeout may interrupt even the first stat or open.
            print("reading", args[i + 1], flush=True)
        preview(folder, *args[i:i+3], look)


if __name__ == "__main__":
    import resource

    mode, folder, *args = sys.argv[1:]
    if mode not in ("thumbs", "look") or not os.path.isabs(folder) or not args or len(args) % 3:
        sys.exit(1)
    folder = folder.rstrip("/") or "/"
    os.nice(10)
    os.environ["VIPS_CONCURRENCY"] = "1"
    for which, cap in ((resource.RLIMIT_AS, 768 * MIB), (resource.RLIMIT_FSIZE, 6 * MIB)):
        soft, _ = resource.getrlimit(which)
        limit = cap if soft == resource.RLIM_INFINITY else min(cap, soft)
        resource.setrlimit(which, (limit, limit))
    look = mode == "look"
    if not look or args[2] != "text":
        prepare_cache()
    preview_batch(folder, args, look)
