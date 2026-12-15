#!/bin/bash
# tailnet-send.sh <peer key> <DNS name> <prepare error> <peer error> [path...]
# Omarchy's Taildrop sender carries files only, so a folder goes as "<name>.zip".
set -euo pipefail
(( $# >= 4 )) || exit 1
peer=$1 machine=$2 failure=$3 unavailable=$4
shift 4
tmp=""
cleanup() {
  if [[ -n $tmp ]]; then rm -rf -- "$tmp"; fi
  if [[ -n $failure ]]; then omarchy-notification-send "$failure"; fi
}
trap cleanup EXIT
[[ -n $peer && $machine =~ ^[[:alnum:]][[:alnum:].-]*$ ]] || exit 1
tmp=$(mktemp -d) || exit 1
if (( $# == 0 )); then
  # Resolve the selected peer *after* the user closes the chooser, just
  # as we do after preparing an archive for a drag.
  status=0
  title=$(omarchy-i18n tailscale.sendToTitle "${machine%%.*}")
  python3 -I "${BASH_SOURCE[0]%/*}/pick-files.py" "$title" >"$tmp/selection" || status=$?
  if (( status == 1 )); then failure=""; exit 0; fi
  (( status == 0 )) || exit 1
  readarray -d '' -t selection < "$tmp/selection"
  # A selection from the file chooser must never turn into a folder ZIP.
  for path in "${selection[@]}"; do [[ -f $path && ! -L $path ]] || exit 1; done
  set -- "${selection[@]}"
fi
(( $# > 0 && $# <= 1024 )) || exit 1
# Keep a stable copy for the sender. If another source changes while
# preparing the batch, cancel before handing any of it to Taildrop.
versions() {
  stat -L --printf='%d:%i:%f:%s:%y:%z\n' -- "$@"
}
before=$(versions "$@")
files=()
for src in "$@"; do
  [[ $src == /* && -r $src && ! -L $src ]] || exit 1
  dest="$tmp/${#files[@]}"
  mkdir -- "$dest"
  if [[ -d $src && ! -v selection ]]; then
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
# A DNS name can change hands while the picker or archiver is busy.
# Mirror Model.parseTailnet's eligibility rules using fresh daemon data.
failure=$unavailable
timeout -k 1 4 tailscale status --json | head -c 8M | jq -se --arg key "$peer" --arg dns "$machine" '
  length == 1 and (.[0] |
    "https://tailscale.com/cap/file-sharing" as $cap |
    .Self as $self |
    [.Peer | to_entries[] | select((.value.DNSName // "" | rtrimstr(".") | ascii_downcase) == ($dns | ascii_downcase))] as $owners |
    .BackendState == "Running" and
    ((($self.CapMap // {}) | has($cap)) or (($self.Capabilities // []) | index($cap) != null)) and
    ($owners | length) == 1 and $owners[0].key == $key and
    ($owners[0].value | .Online == true and
      (if (.TaildropTarget // 0) == 0 then (.UserID // 0) != 0 and .UserID != "" and .UserID == $self.UserID
       else .TaildropTarget == 1 end)))
' >/dev/null
failure="" # Omarchy reports transfer failures itself.
omarchy-tailscale-send "$machine" "${files[@]}"
