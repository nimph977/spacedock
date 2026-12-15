#!/usr/bin/env python3
"""Keep the portal's file boundaries intact, including newlines in names."""
import os
import sys
from gi.repository import Gio, GLib

PORTAL = "org.freedesktop.portal.Desktop"
DESKTOP = "/org/freedesktop/portal/desktop"


def pick(bus, title):
    loop = GLib.MainLoop()
    token = "spacedock_" + os.urandom(12).hex()
    sender = bus.get_unique_name()[1:].replace(".", "_")
    expected = f"{DESKTOP}/request/{sender}/{token}"
    result = None

    def response(_bus, _name, _path, _interface, _member, parameters):
        nonlocal result
        result = parameters.unpack()
        loop.quit()

    def subscribe(path):
        bus.signal_subscribe(PORTAL, "org.freedesktop.portal.Request", "Response",
                             path, None, Gio.DBusSignalFlags.NONE, response)

    # Subscribe before calling OpenFile so an immediate response is visible.
    subscribe(expected)
    options = {"multiple": GLib.Variant("b", True), "handle_token": GLib.Variant("s", token)}
    handle, = bus.call_sync(PORTAL, DESKTOP, "org.freedesktop.portal.FileChooser", "OpenFile",
                            GLib.Variant("(ssa{sv})", ("", title, options)), None,
                            Gio.DBusCallFlags.NONE, 15000, None).unpack()
    if handle != expected:
        subscribe(handle)
    GLib.timeout_add_seconds(600, loop.quit)
    if result is None:
        loop.run()
    if result is None:
        raise TimeoutError
    code, values = result
    if code == 1:
        return []
    if code != 0 or not values.get("uris"):
        raise ValueError
    return values["uris"]


def selection(uris):
    if len(uris) > 1024:
        raise ValueError
    payload = bytearray()
    for uri in uris:
        path, host = GLib.filename_from_uri(uri)
        if host not in (None, "", "localhost") or not os.path.isabs(path):
            raise ValueError
        raw = os.fsencode(path)
        if len(raw) >= 4096 or not os.path.isfile(path) or os.path.islink(path):
            raise ValueError
        payload.extend(raw + b"\0")
        if len(payload) > 128 * 1024:
            raise ValueError
    return payload


if __name__ == "__main__":
    try:
        paths = selection(pick(Gio.bus_get_sync(Gio.BusType.SESSION, None), sys.argv[1]))
        if not paths:
            sys.exit(1)
        sys.stdout.buffer.write(paths)
    except (GLib.Error, OSError, TypeError, ValueError):
        sys.exit(2)
