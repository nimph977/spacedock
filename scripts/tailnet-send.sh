#!/bin/bash
# tailnet-send.sh <machine> <path>...: sends files to a tailnet machine with
# Omarchy's Taildrop sender, which also says how it went. Taildrop carries
# files only, so a folder goes as "<name>.zip".
set -eu
failure=""
if [[ ${1:-} == --notify ]]; then
  failure=$2
  shift 2
fi
tmp=""
cleanup() {
  if [[ -n $tmp ]]; then rm -rf -- "$tmp"; fi
  if [[ -n $failure ]]; then omarchy-notification-send "$failure"; fi
}
trap cleanup EXIT
(( $# >= 2 )) || exit 1
machine=$1; shift
tmp=$(mktemp -d) || exit 1
# Keep a stable copy for the sender. If another source changes while
# preparing the batch, cancel before handing any of it to Taildrop.
versions() {
  stat -L --printf='%d:%i:%f:%s:%y:%z\n' -- "$@"
}
before=$(versions "$@")
files=()
for src in "$@"; do
  [[ $src == /* && -r $src ]] || exit 1
  dest="$tmp/${#files[@]}"
  mkdir -- "$dest"
  if [[ -d $src ]]; then
    src=${src%/}; name=${src##*/}
    [[ -x $src && ! -L $src && $name && $name != . && $name != .. ]] || exit 1
    zip="$dest/$name.zip"
    # Command substitution would strip trailing newlines from the parent.
    bsdtar -a -cf "$zip" -C "${src%/*}/" -- "./$name" 2>"$tmp/warnings"
    # bsdtar can skip an unsupported file (e.g. a FIFO) with exit code 0.
    [[ -s $zip && ! -s $tmp/warnings ]] || exit 1
    files+=("$zip")
  elif [[ -f $src ]]; then
    cp --reflink=auto -- "$src" "$dest/"
    files+=("$dest/${src##*/}")
  else
    exit 1
  fi
done
after=$(versions "$@")
[[ $before == "$after" ]] || exit 1
for file in "${files[@]}"; do
  [[ -f $file && -r $file ]] || exit 1
done
failure="" # Omarchy reports transfer failures itself.
omarchy-tailscale-send "$machine" "${files[@]}"
