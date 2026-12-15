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
files=()
for src in "$@"; do
  [[ $src == /* && -r $src ]] || exit 1
  if [[ -d $src ]]; then
    src=${src%/}; name=${src##*/}
    [[ -x $src && $name && $name != . && $name != .. ]] || exit 1
    mkdir -- "$tmp/${#files[@]}"
    zip="$tmp/${#files[@]}/$name.zip"
    # Command substitution would strip trailing newlines from the parent.
    bsdtar -a -cf "$zip" -C "${src%/*}/" -- "./$name"
    [[ -s $zip ]] || exit 1
    files+=("$zip")
  elif [[ -f $src ]]; then
    files+=("$src")
  else
    exit 1
  fi
done
# An earlier file may have disappeared while we packed a later folder.
for file in "${files[@]}"; do
  [[ -f $file && -r $file ]] || exit 1
done
failure="" # Omarchy reports transfer failures itself.
omarchy-tailscale-send "$machine" "${files[@]}"
