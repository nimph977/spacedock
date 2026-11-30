#!/bin/bash
# Draws an Omarchy icon set for the dock alone, so the dock can show a set
# other than the one `omarchy icons set` put on the whole desktop.
#
#   icon-set.sh list        set names, one per line ("original" included)
#   icon-set.sh <set>       "<icon name>\t<file>" lines the dock uses in place
#                           of what the app library resolves
#
# A set is drawn like omarchy-theme-set-icons does it (the user's
# ~/.config/omarchy/icons/<set> laid over the built-in one, *.svg.tpl rendered
# in the current theme's colours) but into the dock's cache, never into the
# hicolor links Omarchy owns. Every icon those links replace and the chosen set
# does not draw gets its packaged file back, so "original" is every app's own
# icon whatever the desktop set is.

set -u
shopt -s nullglob

OMARCHY_PATH=${OMARCHY_PATH:-/usr/share/omarchy}
USER_SETS="$HOME/.config/omarchy/icons"
CURRENT="$HOME/.local/state/omarchy/current"
LINKS="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/scalable/apps"

if [[ ${1:-} == "list" ]]; then
  { for d in "$OMARCHY_PATH/icons"/*/ "$USER_SETS"/*/; do d=${d%/}; echo "${d##*/}"; done; echo original; } | sort -u
  exit 0
fi

SET=${1:-}
# The name is joined into paths.
[[ $SET =~ ^[a-z0-9_][a-z0-9._+-]*$ ]] || { echo "bad set name" >&2; exit 1; }

OUT="${XDG_CACHE_HOME:-$HOME/.cache}/spacedock/icons/$SET"
rm -rf "$OUT"
mkdir -p "$OUT"

if [[ $SET != original ]]; then
  src=$(mktemp -d)
  trap 'rm -rf "$src"' EXIT
  for dir in "$OMARCHY_PATH/icons/$SET" "$USER_SETS/$SET"; do
    for icon in "$dir"/*.svg "$dir"/*.svg.tpl; do
      # A set cloned from git keeps its symlinks out, as Omarchy does.
      [[ -f $icon && ! ( -L $icon && -e $dir/.git ) ]] || continue
      name=${icon##*/}
      rm -f "$src/${name%.tpl}" "$src/${name%.tpl}.tpl"
      cp "$icon" "$src/$name"
    done
  done
  for icon in "$src"/*.svg; do mv "$icon" "$OUT/"; done
  omarchy-theme-set-templates --icons "$CURRENT/theme" "$OUT" "$src" >/dev/null 2>&1
fi

for icon in "$OUT"/*.svg; do
  name=${icon##*/}
  printf '%s\t%s\n' "${name%.svg}" "$icon"
done

# Icons the desktop set links over the packaged ones: the packaged file back.
for link in "$LINKS"/*.svg; do
  [[ -L $link && $(readlink "$link") == "$CURRENT/icons/"* ]] || continue
  name=${link##*/}
  name=${name%.svg}
  [[ -f $OUT/$name.svg ]] && continue
  found=""
  for f in /usr/share/icons/hicolor/scalable/apps/"$name".svg \
           /var/lib/flatpak/exports/share/icons/hicolor/scalable/apps/"$name".svg \
           /usr/share/pixmaps/"$name".svg; do
    [[ -f $f ]] && { found=$f; break; }
  done
  if [[ -z $found ]]; then
    # Largest PNG, packaged or the user's own.
    found=$(ls -1 /usr/share/icons/hicolor/*/apps/"$name".png "${LINKS%/scalable/apps}"/*/apps/"$name".png 2>/dev/null \
      | awk -F/ 'NF > 2 { print $(NF-2) "\t" $0 }' | sort -V | tail -1 | cut -f2)
    [[ -n $found ]] || found=$(ls /usr/share/pixmaps/"$name".png 2>/dev/null)
  fi
  [[ -n $found ]] && printf '%s\t%s\n' "$name" "$found"
done
exit 0
