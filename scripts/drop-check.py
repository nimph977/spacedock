#!/usr/bin/env python3
"""Check a hover, or recheck and open using the same GIO desktop entry."""

import json
import os
import re
import sys

from gi.repository import Gio, GioUnix, GLib


def version(path):
    info = os.stat(path)
    return f"{info.st_dev}:{info.st_ino}:{info.st_mtime_ns}:{info.st_ctime_ns}:{info.st_size}"


def accepts_batch(app):
    # GIO can spawn once per file even if Exec has no file field. Require
    # a single, standalone list field for a multi-file drop. %% is literal.
    command = app.get_commandline()
    if not command:
        return False
    fields = re.findall(r"%[fFuUdDnN]", command.replace("%%", ""))
    # GIO expands file lists before parsing quotes. A quoted list becomes
    # one argument. Mask quotes and escapes without creating word breaks.
    raw = re.sub(r"""'[^']*'|"(?:\\.|[^"\\])*"|\\.""", "_", command)
    return (fields in (["%F"], ["%U"])
            and fields[0] in raw.split()[1:]
            and fields[0] in GLib.shell_parse_argv(command)[1][1:])


def checked_files(app, paths):
    if len(paths) > 1 and not accepts_batch(app):
        return None
    types = [t.lower() for t in (app.get_supported_types() or [])]
    if not types:
        return None

    files = []
    for path in paths:
        file = Gio.File.new_for_path(path)
        info = file.query_info(
            Gio.FILE_ATTRIBUTE_STANDARD_CONTENT_TYPE, Gio.FileQueryInfoFlags.NONE, None
        )
        actual = info.get_content_type()
        if not actual:
            return None
        group = actual.partition("/")[0] + "/*"
        if not any(t == group or Gio.content_type_is_a(actual, t) for t in types):
            return None
        files.append(file)
    return files


def run(launch):
    # JSON may expand each escaped control character to six bytes.
    if not launch and len(sys.argv) > 1:
        desktop_file, paths = sys.argv[1], sys.argv[2:]
    else:
        desktop_file, paths = json.loads(sys.stdin.buffer.readline(1024 * 1024))
    if (not isinstance(desktop_file, str) or not desktop_file.endswith(".desktop")
            or "/" in desktop_file or "\0" in desktop_file
            or not isinstance(paths, list) or not 1 <= len(paths) <= 1024
            or any(not isinstance(p, str) or not os.path.isabs(p) or "\0" in p for p in paths)
            or sum(len(os.fsencode(path)) + 1 for path in paths) > 128 * 1024):
        return False

    app = GioUnix.DesktopAppInfo.new(desktop_file)
    if not app:
        return False
    filename = app.get_filename()
    stamp = version(filename)
    if launch and sys.stdin.buffer.readline(256).strip() != stamp.encode():
        return False
    versions = [version(path) for path in paths] if launch else []
    files = checked_files(app, paths)
    if not files or stamp != version(filename):
        return False
    if not launch:
        print(stamp)
        return True

    # Wait for the dock to confirm the workspace. Do not resolve the id a
    # second time through gtk-launch after checking this specific app.
    print("spacedock-ready", flush=True)
    if (sys.stdin.buffer.readline(16) != b"open\n" or stamp != version(filename)
            or versions != [version(path) for path in paths]):
        return False
    # The opened app may outlive the short-lived Quickshell pipes.
    with open(os.devnull, "wb") as sink:
        os.dup2(sink.fileno(), sys.stdout.fileno())
        os.dup2(sink.fileno(), sys.stderr.fileno())
    return app.launch(files, None)


if __name__ == "__main__":
    try:
        sys.exit(0 if run(sys.argv[1:] == ["--launch"]) else 1)
    except (GLib.Error, OSError, TypeError, ValueError):
        # Missing desktop entry, vanished file or unreadable metadata.
        sys.exit(1)
