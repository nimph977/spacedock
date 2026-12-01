#!/bin/bash
# The MIME types each installed app opens, from its desktop file:
# "<desktop id>\t<type;type;...>" per line. Earlier data dirs win, as in
# the XDG lookup.
set -u
IFS=: read -ra dirs <<< "${XDG_DATA_HOME:-$HOME/.local/share}:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
declare -A seen
for d in "${dirs[@]}"; do
  for f in "$d"/applications/*.desktop; do
    [[ -f $f ]] || continue
    id=${f##*/}; id=${id%.desktop}
    [[ -n ${seen[$id]:-} ]] && continue
    seen[$id]=1
    m=$(grep -m1 '^MimeType=' "$f" 2>/dev/null) || continue
    printf '%s\t%s\n' "$id" "${m#MimeType=}"
  done
done
exit 0
