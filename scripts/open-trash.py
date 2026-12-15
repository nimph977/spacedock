#!/usr/bin/env python3
"""Open Trash with the current default directory handler, or Folio for Restore."""

import os
from pathlib import Path
import sys

from gi.repository import Gio, GioUnix, GLib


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
        return 0 if app.launch_uris(["trash:///"], None) else 1

    # Flea accepts local paths only. Folio recognises this directory as its
    # Trash view but opens Home if it doesn't exist before the first deletion.
    files = Path(GLib.get_user_data_dir()) / "Trash" / "files"
    mask = os.umask(0o077)
    try:
        files.mkdir(parents=True, exist_ok=True)
    finally:
        os.umask(mask)
    return 0 if app.launch([Gio.File.new_for_path(str(files))], None) else 1


if __name__ == "__main__":
    try:
        sys.exit(open_trash("--restore" in sys.argv[1:]))
    except (GLib.Error, OSError, TypeError):
        sys.exit(1)
