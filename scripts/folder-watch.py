#!/usr/bin/env python3
"""Map one inotify watch per inode to the logical paths that depend on it."""

from collections import deque
from functools import cache
import json
import os
import stat
import sys


def plan(paths):
    nodes, routes, guards, missing = {}, {}, {}, []

    @cache
    def watch(path):
        try:
            st = os.stat(path)
            if stat.S_ISDIR(st.st_mode) and os.access(path, os.R_OK):
                return nodes.setdefault(f"{st.st_dev}:{st.st_ino}", path)
        except OSError:
            pass
        return None

    def guard(name, index):
        # A link can revisit the same ancestor more than once.
        targets = guards.setdefault(name, [])
        if not targets or targets[-1] != index:
            targets.append(index)

    for index, path in enumerate(paths):
        if not os.path.isabs(path):
            missing.append(index)
            continue
        # Follow links component by component. realpath alone would lose the
        # names of intermediate links, which can themselves be replaced.
        base, links = "/", 0
        parts = deque(path.split("/"))
        while True:
            parent = watch(base)
            if parent:
                guard(parent, index)  # MOVE_SELF, DELETE_SELF or UNMOUNT
            if not parts:
                if parent:
                    routes.setdefault(parent, []).append(index)
                else:
                    missing.append(index)
                break
            name = parts.popleft()
            if name in ("", "."):
                continue
            if name == "..":
                base = os.path.dirname(base)
                continue
            if parent:
                # The nearest existing parent also detects missing paths returning.
                guard(os.path.join(parent, name), index)
            child = os.path.join(base, name)
            try:
                mode = os.lstat(child).st_mode
                if stat.S_ISDIR(mode):
                    base = child
                    continue
                if not stat.S_ISLNK(mode) or links >= 40:
                    missing.append(index)
                    break
                target = os.readlink(child)
                links += 1
                if target.startswith("/"):
                    base = "/"
                parts.extendleft(reversed(target.split("/")))
            except OSError:
                missing.append(index)
                break
    return dict(nodes=nodes, routes=routes, guards=guards, missing=missing)


if __name__ == "__main__":
    state, layout, *paths = sys.argv[1:]
    for directory in (state, layout):
        if os.path.isabs(directory):
            try:
                os.makedirs(directory, exist_ok=True)
            except OSError:
                pass  # Keep observing the readable directories.
    print(json.dumps(plan(paths), separators=(",", ":")))
