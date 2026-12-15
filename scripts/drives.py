#!/usr/bin/env python3
"""Pair mounted devices with mount IDs, and check the open target of a drop."""
import json
import os
from pathlib import Path
import subprocess
import sys


def table(key, *command):
    result = subprocess.run(command, capture_output=True, check=True, timeout=8)
    return json.loads(result.stdout)[key]


def discover():
    devices = table("blockdevices", "lsblk", "-J", "-l", "-p", "-o",
                    "PATH,PKNAME,TYPE,LABEL,MOUNTPOINT,HOTPLUG,DISK-SEQ,MAJ:MIN")
    if any(row.get("hotplug") for row in devices):
        mounts = table("filesystems", "findmnt", "-J", "-l", "-v", "-o", "ID,MAJ:MIN,SOURCE,TARGET")
        for device in devices:
            target = device.get("mountpoint")
            if not target or not target.startswith("/"):
                continue
            rows = [m for m in mounts if m.get("target") == target]
            if len(rows) == 1:
                mount = rows[0]
                number = mount["maj:min"]
                # Btrfs subvolumes can have an anonymous device number.
                if (number == device["maj:min"] or
                        (number.startswith("0:") and mount.get("source") == device["path"])):
                    device["mountId"] = str(mount["id"])
    return devices


def verify(fd, target, dev, disk, sequence, mount_id):
    # Check the inherited descriptor, not just the current pathname. After
    # validation the copy also stages and publishes through that descriptor.
    if not (sequence.isdecimal() and int(sequence) > 0 and mount_id.isdecimal()):
        return False
    info = Path(f"/proc/self/fdinfo/{fd}").read_text().splitlines()
    if not any(row.split() == ["mnt_id:", mount_id] for row in info):
        return False
    devices = discover()
    by_path = {row["path"]: row for row in devices}
    if len(devices) != len(by_path):
        return False
    device = by_path[dev]
    if device.get("mountpoint") != target or device.get("mountId") != mount_id:
        return False
    for _ in range(8):
        if not device.get("pkname"):
            break
        device = by_path[device["pkname"]]
    return (device["path"] == disk and device["type"] == "disk"
            and device["hotplug"] is True and not device.get("pkname")
            and str(device["disk-seq"]) == sequence
            and os.path.samestat(os.fstat(int(fd)), os.stat(target)))


if __name__ == "__main__":
    try:
        if len(sys.argv) == 1:
            print(json.dumps({"blockdevices": discover()}))
        elif not verify(*sys.argv[1:]):
            sys.exit(1)
    except (OSError, KeyError, ValueError, TypeError, subprocess.SubprocessError):
        sys.exit(1)
