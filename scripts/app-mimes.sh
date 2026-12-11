#!/bin/bash
# The MIME types each installed app opens, from its desktop file:
# "<desktop id>\t<type;type;...>" per line. Earlier data dirs win, as in
# the XDG lookup.
set -u
shopt -s nullglob
IFS=: read -ra dirs <<< "${XDG_DATA_HOME:-$HOME/.local/share}:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
declare -A seen
files=()
for d in "${dirs[@]}"; do
  for f in "$d"/applications/*.desktop; do
    [[ -f $f ]] || continue
    id=${f##*/}; id=${id%.desktop}
    [[ -n ${seen[$id]:-} ]] && continue
    seen[$id]=1
    files+=("$f")
  done
done
((${#files[@]})) || exit 0
grep -m1 -HZ '^MimeType=' -- "${files[@]}" 2>/dev/null | while IFS= read -r -d '' path && IFS= read -r rest; do
  id=${path##*/}
  printf '%s\t%s\n' "${id%.desktop}" "${rest#MimeType=}"
done
exit 0
