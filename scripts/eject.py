#!/usr/bin/env python3
"""Unmount a hot-plug disk, lock its LUKS containers and try to power it off."""

import json
import re
import subprocess
import sys


def read_table(command, key):
    result = subprocess.run(command, check=True, capture_output=True, timeout=10)
    rows = json.loads(result.stdout)[key]
    if not isinstance(rows, list) or not rows:
        raise ValueError("Empty device or mount table")
    return rows


def mount_table():
    # A filtered findmnt can exit 1 both on error and on no match. Read the
    # complete table instead. Match aliases by device number and subvolumes
    # by source (without the [/subvolume] suffix).
    rows = read_table(["findmnt", "-J", "-l", "-v", "-o", "MAJ:MIN,SOURCE,TARGET"], "filesystems")
    for row in rows:
        if not (re.fullmatch(r"[0-9]+:[0-9]+", row["maj:min"]) and row["target"].startswith("/")
                and isinstance(row["source"], str) and row["source"]):
            raise ValueError("Invalid mount information")
    if not any(row["target"] == "/" for row in rows):
        raise ValueError("Incomplete mount table")
    return rows


def mounts(device, table):
    matches = {}
    for row in table:
        number, source, target = row["maj:min"], row["source"], row["target"]
        if number != device["maj:min"]:
            if source != device["path"]:
                continue
            # A subvolume can have an anonymous device number.
            if not number.startswith("0:"):
                raise ValueError("Mount source and device number disagree")
        if target in matches:
            raise ValueError("Ambiguous mount target")
        matches[target] = (number, source)
    return matches


def snapshot(disk, locked):
    # The kernel can reuse both the device path and major:minor on hotplug.
    root, = read_table(["lsblk", "-J", "-p", "--tree", "-o",
                        "PATH,TYPE,HOTPLUG,MAJ:MIN,DISK-SEQ,MOUNTPOINTS", "--", disk], "blockdevices")
    if (root["path"] != disk or root["type"] != "disk" or root["hotplug"] is not True
            or not re.fullmatch(r"[1-9][0-9]*", str(root["disk-seq"]))):
        raise ValueError("Not the selected hot-plug disk")
    table = mount_table()
    if any(mounts(device, table) for device in locked):
        raise ValueError("Locked volume still mounted")

    devices = {}
    numbers = set()

    def walk(device, parent):
        path, number = device["path"], device["maj:min"]
        if (not path.startswith("/dev/") or not re.fullmatch(r"[0-9]+:[0-9]+", number)
                or number in numbers):
            raise ValueError("Invalid or ambiguous block device")
        numbers.add(number)

        # Only plain disks, their partitions and a single LUKS mapping per
        # backing device can be released here. Even unmounted holders matter.
        children = device.pop("children", [])
        if not isinstance(children, list):
            raise ValueError("Invalid block dependencies")
        if children:
            types = [child["type"] for child in children]
            partitions = device["type"] == "disk" and set(types) == {"part"}
            encrypted = device["type"] in ("disk", "part") and types == ["crypt"]
            if not (partitions or encrypted):
                raise ValueError("Unsupported block dependency")

        mounted = mounts(device, table)
        targets = mounted.keys()
        points = device["mountpoints"]
        if (not isinstance(points, list) or targets != {p for p in points if p is not None}
                or targets & {"/", "/boot", "/home", "/usr", "/var"} or targets and children):
            raise ValueError("Inconsistent, protected or busy mount")

        # Flatten in child-first order and retain the parent for locking.
        for child in children:
            walk(child, path)
        if path in devices:
            raise ValueError("Duplicate block device path")
        device["parent"] = parent
        device["mountpoints"] = mounted
        devices[path] = device

    walk(root, None)
    return devices


def eject(disk, selected, mountpoint, sequence):
    locked = []
    expected = snapshot(disk, locked)
    if str(expected[disk]["disk-seq"]) != sequence:
        raise ValueError("Selected disk has been replaced")
    if selected not in expected or mountpoint not in expected[selected]["mountpoints"]:
        raise ValueError("Selected mount has changed")

    # The only permitted changes are the unmounts and locks we requested.
    # Check every remaining device, including siblings, before each command.
    def verify():
        if snapshot(disk, locked) != expected:
            raise ValueError("Disk or mounts changed during removal")

    for path, device in list(expected.items()):
        if device["mountpoints"]:
            verify()
            subprocess.run(["udisksctl", "unmount", "-b", path], check=True, timeout=60)
            device["mountpoints"].clear()
        if device["type"] == "crypt":
            verify()
            subprocess.run(["udisksctl", "lock", "-b", device["parent"]], check=True, timeout=60)
            locked.append(expected.pop(path))

    verify()
    # Some card readers cannot power off. Only report safe removal after a
    # second check in case something remounted during the failed attempt.
    if subprocess.run(["udisksctl", "power-off", "-b", disk], timeout=60).returncode:
        verify()


if __name__ == "__main__":
    disk, selected, mountpoint, sequence, done, failed = sys.argv[1:]
    notify = ["notify-send", "-i", "drive-removable-media"]
    try:
        eject(disk, selected, mountpoint, sequence)
    except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError, AttributeError):
        # Never pass arbitrary command output to a markup-capable notification.
        subprocess.run(notify + ["-u", "critical", "--", failed])
        sys.exit(1)
    subprocess.run(notify + ["--", done])
