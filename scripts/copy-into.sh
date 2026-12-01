#!/bin/bash
# copy-into.sh <dir> <path>...: copies files and folders into dir, never over
# what is there: a taken name becomes "name 2.ext", "name 3.ext", ...
set -u
dest=$1; shift
[[ -d $dest ]] || exit 1
for src in "$@"; do
  [[ -e $src ]] || continue
  name=${src%/}; name=${name##*/}
  # Dropped where it already is.
  [[ $(realpath -- "$(dirname -- "$src")") == $(realpath -- "$dest") ]] && continue
  stem=$name; ext=""
  if [[ ! -d $src && $name == ?*.* ]]; then stem=${name%.*}; ext=".${name##*.}"; fi
  target="$dest/$name"; n=2
  while [[ -e $target ]]; do target="$dest/$stem $n$ext"; n=$((n + 1)); done
  cp -r -- "$src" "$target"
done
