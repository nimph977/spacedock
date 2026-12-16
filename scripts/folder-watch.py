#!/usr/bin/env python3
"""Map one inotify watch per inode to the logical paths that depend on it."""

import _json
import _stat
import posix
import sys

_S_ISDIR = _stat.S_ISDIR
_S_ISLNK = _stat.S_ISLNK
_ENC = _json.encode_basestring_ascii


def _join(base, name):
    return "/" + name if base == "/" else base + "/" + name


def _dirname(path):
    i = path.rfind("/")
    return "/" if i <= 0 else path[:i]


def _makedirs(path):
    parts = []
    cur = path.rstrip("/") or "/"
    while cur != "/":
        try:
            posix.stat(cur)
            break
        except FileNotFoundError:
            parts.append(cur)
            cur = _dirname(cur)
    for d in reversed(parts):
        try:
            posix.mkdir(d)
        except FileExistsError:
            pass


def _dump_plan(data):
    nodes = ",".join(_ENC(k) + ":" + _ENC(v) for k, v in data["nodes"].items())
    routes = ",".join(_ENC(k) + ":[" + ",".join(map(str, v)) + "]" for k, v in data["routes"].items())
    guards = ",".join(_ENC(k) + ":[" + ",".join(map(str, v)) + "]" for k, v in data["guards"].items())
    missing = ",".join(map(str, data["missing"]))
    return '{"nodes":{' + nodes + '},"routes":{' + routes + '},"guards":{' + guards + '},"missing":[' + missing + "]}"


def plan(paths):
    nodes, routes, guards, missing = {}, {}, {}, []
    watched = {}

    def watch(path):
        if path in watched:
            return watched[path]
        result = None
        try:
            st = posix.stat(path)
            if _S_ISDIR(st.st_mode) and posix.access(path, posix.R_OK):
                result = nodes.setdefault(f"{st.st_dev}:{st.st_ino}", path)
        except OSError:
            pass
        watched[path] = result
        return result

    def guard(name, index):
        # A link can revisit the same ancestor more than once.
        targets = guards.get(name)
        if targets is None:
            guards[name] = [index]
        elif targets[-1] != index:
            targets.append(index)

    for index, path in enumerate(paths):
        if not path.startswith("/"):
            missing.append(index)
            continue
        # Follow links component by component. realpath alone would lose the
        # names of intermediate links, which can themselves be replaced.
        base, links = "/", 0
        # Store remaining parts reversed so pop() is O(1) without deque.
        parts = path.split("/")[::-1]
        while True:
            parent = watch(base)
            if parent:
                guard(parent, index)  # MOVE_SELF, DELETE_SELF or UNMOUNT
            if not parts:
                if parent:
                    r = routes.get(parent)
                    if r is None:
                        routes[parent] = [index]
                    else:
                        r.append(index)
                else:
                    missing.append(index)
                break
            name = parts.pop()
            if not name or name == ".":
                continue
            if name == "..":
                base = _dirname(base)
                continue
            if parent:
                # The nearest existing parent also detects missing paths returning.
                guard(_join(parent, name), index)
            child = _join(base, name)
            try:
                mode = posix.lstat(child).st_mode
                if _S_ISDIR(mode):
                    base = child
                    continue
                if not _S_ISLNK(mode) or links >= 40:
                    missing.append(index)
                    break
                target = posix.readlink(child)
                links += 1
                if target.startswith("/"):
                    base = "/"
                parts.extend(target.split("/")[::-1])
            except OSError:
                missing.append(index)
                break
    return dict(nodes=nodes, routes=routes, guards=guards, missing=missing)


if __name__ == "__main__":
    argv = sys.argv[1:]
    two_phase = bool(argv and argv[0] == "--two-phase")
    if two_phase:
        argv = argv[1:]
    state, layout, *paths = argv
    for directory in (state, layout):
        if directory.startswith("/"):
            try:
                _makedirs(directory)
            except OSError:
                pass  # Keep observing the readable directories.
    sys.stdout.write(_dump_plan(plan(paths)) + "\n")
    sys.stdout.flush()
    if two_phase and sys.stdin.readline():
        sys.stdout.write(_dump_plan(plan(paths)) + "\n")
        sys.stdout.flush()
