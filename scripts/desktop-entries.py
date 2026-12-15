#!/usr/bin/env python3
"""Read changed launchers in a fresh process, in XDG precedence order."""

import json
import sys

from gi.repository import GioUnix, GLib


def metadata(key):
    try:
        app = GioUnix.DesktopAppInfo.new(key + ".desktop")
        if not app or app.get_is_hidden():
            return None
        command = app.get_commandline()
        return dict(id=key, name=app.get_name(), icon=app.get_locale_string("Icon") or "",
                    startupClass=app.get_startup_wm_class() or "", noDisplay=app.get_nodisplay(),
                    runInTerminal=app.get_boolean("Terminal"),
                    command=GLib.shell_parse_argv(command)[1] if command else [])
    except (GLib.Error, TypeError):
        return None


if __name__ == "__main__":
    keys = json.loads(sys.stdin.buffer.readline(256 * 1024))
    print(json.dumps({key: metadata(key) for key in keys if key and "/" not in key}))
