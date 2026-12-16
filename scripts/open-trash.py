#!/usr/bin/env python3
"""Open Trash with the current default directory handler, or Folio for Restore."""

import os
import sys

from gi.repository import Gio, GioUnix, GLib


def detach_stdio():
    # The opened file manager outlives Quickshell's short-lived Process pipes.
    # Closing those pipes when this helper exits makes apps that log to
    # stdout/stderr (such as Rust/Flea) abort with EPIPE.
    fd = os.open(os.devnull, os.O_RDWR)
    try:
        for target in (0, 1, 2):
            os.dup2(fd, target)
    finally:
        if fd > 2:
            os.close(fd)


def open_trash(restore):
    app = None if restore else Gio.AppInfo.get_default_for_type("inode/directory", False)
    if not app:
        try:
            app = GioUnix.DesktopAppInfo.new("folio.desktop")
        except TypeError:
            # Some PyGObject versions raise on a null constructor result.
            return 3
        if not app:
            return 3

    # A scheme handler can be a different app from the user's file manager.
    # Give the URI directly to the chosen app. Folio needs the local path
    # even though its desktop entry accepts URIs.
    if app.supports_uris() and app.get_id() != "folio.desktop":
        detach_stdio()
        return 0 if app.launch_uris(["trash:///"], None) else 1

    # Flea accepts local paths only. Folio recognises this directory as its
    # Trash view but opens Home if it doesn't exist before the first deletion.
    files = os.path.join(GLib.get_user_data_dir(), "Trash", "files")
    mask = os.umask(0o077)
    try:
        os.makedirs(files, exist_ok=True)
    finally:
        os.umask(mask)
    detach_stdio()
    return 0 if app.launch([Gio.File.new_for_path(files)], None) else 1


if __name__ == "__main__":
    try:
        sys.exit(open_trash("--restore" in sys.argv[1:]))
    except (GLib.Error, OSError, TypeError):
        sys.exit(1)
