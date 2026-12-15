#!/usr/bin/env python3
"""Read changed launchers in a fresh process, in XDG precedence order."""

import json
import os
import re
import sys

from gi.repository import GioUnix, GLib


def command_argv(command):
    """Match Quickshell's no-file command, including embedded field codes."""
    if not command:
        return []

    # Keep quoted and escaped text literal. A field without a value removes
    # just that field, so --open=%f remains a single argument, --open=.
    def expand(match):
        code = match[1]
        if code is None:
            return match[0]
        return "%" if code == "%" else ""

    plain = re.sub(r"""'[^']*'|"(?:\\.|[^"\\])*"|\\.|%([%a-zA-Z])""", expand, command)
    return GLib.shell_parse_argv(plain)[1]


def describe(key, app, path, command):
    # A MIME-only edit matters to a pending drop even when the icon,
    # command and window matching fields are unchanged.
    source = os.stat(path)
    stamp = f"{source.st_dev}:{source.st_ino}:{source.st_ctime_ns}"
    return dict(id=key, stamp=stamp, name=app.get_name(), icon=app.get_locale_string("Icon") or "",
                startupClass=app.get_startup_wm_class() or "", noDisplay=app.get_nodisplay(),
                genericName=app.get_generic_name() or "", comment=app.get_description() or "",
                keywords=app.get_keywords() or [], runInTerminal=app.get_boolean("Terminal"),
                command=command_argv(command))


def unavailable(key, path):
    """GIO rejects missing Exec/TryExec just like hidden or deleted files."""
    file = GLib.KeyFile.new()
    file.load_from_file(path, GLib.KeyFileFlags.NONE)
    group = "Desktop Entry"
    keys, _ = file.get_keys(group)
    if file.get_string(group, "Type") != "Application" or ("Hidden" in keys and file.get_boolean(group, "Hidden")):
        return None
    if "TryExec" in keys and not GLib.find_program_in_path(file.get_string(group, "TryExec")):
        return {"missing": True}
    command = file.get_string(group, "Exec")
    program = GLib.shell_parse_argv(command)[1][0]
    if not program or GLib.find_program_in_path(program):
        return None
    result = {"missing": True}
    if "/" not in program and "Terminal" in keys and file.get_boolean(group, "Terminal"):
        # A TUI already known to Quickshell may resolve only in the login
        # shell. Read its new arguments without running a profile in a scan.
        file.remove_key(group, "Exec")
        result["terminal"] = describe(key, GioUnix.DesktopAppInfo.new_from_keyfile(file), path, command)
    return result


def metadata(key):
    row = None
    try:
        filename = key + ".desktop"
        try:
            app = GioUnix.DesktopAppInfo.new(filename)
        except TypeError:
            app = None
        if app and app.get_is_hidden():
            return None
        path = app.get_filename() if app else None
        if app:
            row = describe(key, app, path, app.get_commandline())
        # GIO may skip a login-only TUI and return a lower-priority app.
        # Let AppCatalog check the override against Quickshell's command.
        for directory in (GLib.get_user_data_dir(), *GLib.get_system_data_dirs()):
            candidate = os.path.join(directory, "applications", filename)
            if candidate == path:
                break
            if os.path.isfile(candidate):
                override = unavailable(key, candidate)
                if not row:
                    return override
                if override and "terminal" in override:
                    row["terminal"] = override["terminal"]
                break
    except (GLib.Error, OSError, TypeError):
        # A malformed override should not mask an otherwise valid GIO entry.
        pass
    return row


if __name__ == "__main__":
    keys = json.loads(sys.stdin.buffer.readline(256 * 1024))
    print(json.dumps({key: metadata(key) for key in keys if key and "/" not in key}))
