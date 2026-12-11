#!/bin/bash
# eject.sh <disk> <done text> <failed text>: unmounts every filesystem on the
# disk, locks its unlocked LUKS containers, powers it off, then says so.
set -u
disk=$1 done_text=$2 failed_text=$3
fail() { notify-send -u critical -i drive-removable-media "$failed_text" "$1"; exit 1; }

# Children before parents: a filesystem before the container it lives in.
while read -r dev type; do
  if findmnt -n -S "$dev" >/dev/null; then
    out=$(udisksctl unmount -b "$dev" 2>&1) || fail "$out"
  fi
  if [[ $type == crypt ]]; then
    backing=$(lsblk -n -d -p -o PKNAME "$dev")
    out=$(udisksctl lock -b "$backing" 2>&1) || fail "$out"
  fi
done < <(lsblk -l -n -p -o PATH,TYPE "$disk" | tac)

# Some readers cannot be powered off; unmounted, they are still safe to pull.
udisksctl power-off -b "$disk" >/dev/null 2>&1
notify-send -i drive-removable-media "$done_text"
