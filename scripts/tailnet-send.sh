#!/bin/bash
# tailnet-send.sh <machine> <path>...: sends files to a tailnet machine with
# Omarchy's Taildrop sender, which also says how it went. Taildrop carries
# files only, so a folder goes as "<name>.zip".
set -u
machine=$1; shift
tmp=$(mktemp -d) || exit 1
trap 'rm -rf -- "$tmp"' EXIT
files=()
for src in "$@"; do
  [[ -e $src ]] || continue
  if [[ -d $src ]]; then
    name=${src%/}; name=${name##*/}
    mkdir -p -- "$tmp/${#files[@]}"
    zip="$tmp/${#files[@]}/$name.zip"
    bsdtar -a -cf "$zip" -C "$(dirname -- "$src")" -- "$name" || continue
    files+=("$zip")
  else
    files+=("$src")
  fi
done
((${#files[@]})) && omarchy-tailscale-send "$machine" "${files[@]}"
