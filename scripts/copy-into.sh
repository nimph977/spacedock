#!/bin/bash
# Stage each item on the destination filesystem. A competing drop, a directory
# or even a dangling symlink must never become the target of a recursive copy.
set -eu
dest=$1; shift
[[ -d $dest && $# -gt 0 ]] || exit 1
# Keep staging, cleanup and publishing on the same filesystem even if
# the mountpoint or directory name is reused during a long copy.
requested=$dest
exec {folder}< "$requested"
dest=/proc/self/fd/$folder
if [[ $1 == --drive ]]; then
  (( $# >= 6 )) || exit 1
  /usr/bin/python3 -I -S "${BASH_SOURCE[0]%/*}/drives.py" "$folder" "$requested" "$2" "$3" "$4" "$5"
  shift 5
fi
limit=$(getconf NAME_MAX "$dest")
[[ $limit =~ ^[1-9][0-9]*$ ]] || exit 1
# Count bytes for the filesystem, but trim whole UTF-8 characters below.
LC_ALL=C.UTF-8
fits() {
  local LC_ALL=C
  (( ${#1} <= limit ))
}

stage=$(mktemp -d -- "$dest/.spacedock-XXXXXXXX") || exit 1
cleanup() {
  # cp can leave read-only copies behind on an error. Only adjust the
  # directories in our unpublished copy, never symlinks or the source.
  if [[ -d $stage/item && ! -L $stage/item ]]; then
    find -P "$stage" -type d -exec chmod u+rwx -- {} \; 2>/dev/null || :
  fi
  if ! rm -rf -- "$stage"; then
    printf '%s\n' "${stage##*/}"
    exit 1
  fi
}
trap cleanup EXIT

for src in "$@"; do
  src=${src%/}
  [[ $src == /* && ( -e $src || -L $src ) ]] || exit 1
  [[ ${src%/*}/ -ef $dest ]] && continue
  name=${src##*/}
  [[ $name && $name != . && $name != .. ]] || exit 1
  cp -rT -- "$src" "$stage/item"
  [[ $dest -ef $requested && ( -e $stage/item || -L $stage/item ) ]] || exit 1

  stem=$name; ext=""
  if [[ ! -d $src && $name == ?*.* ]]; then stem=${name%.*}; ext=".${name##*.}"; fi
  suffix=""; n=2
  while [[ -e $stage/item || -L $stage/item ]]; do
    # If the extension alone leaves no space for a number, treat the
    # whole name as the stem.
    if ! fits "$suffix$ext"; then stem+=$ext; ext=""; fi
    while ! fits "$stem$suffix$ext"; do
      [[ $stem ]] || exit 1
      stem=${stem%?}
    done
    target="$dest/$stem$suffix$ext"
    # --update=none leaves the staged item in place if a name is taken.
    [[ $dest -ef $requested ]] || exit 1
    if [[ ! -e $target && ! -L $target ]]; then
      mv -T --no-copy --update=none -- "$stage/item" "$target"
    fi
    suffix=" $n"; n=$((n + 1))
  done
  [[ $dest -ef $requested && ( -e $target || -L $target ) ]] || exit 1
done
