#!/bin/bash
# Draws an Omarchy icon set for the dock alone, so the dock can show a set
# other than the one `omarchy icons set` put on the whole desktop.
#
#   icon-set.sh list        set names, one per line ("original" included)
#   icon-set.sh drawn       icon names the desktop's set draws, one per line
#   icon-set.sh <set>       "<icon name>\t<file>" lines the dock uses in place
#                           of what the app library resolves
#   icon-set.sh own         the same for the dock's own glyphs alone, in the
#                           desktop's set (when the dock follows it)
#
# The dock's own glyphs (its apps button) are templates in the plugin's
# icons/<set>, drawn with the set they belong to.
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

# Names the desktop's set draws in the theme's colours.
if [[ ${1:-} == "drawn" ]]; then
  for icon in "$CURRENT/icons"/*.svg; do name=${icon##*/}; echo "${name%.svg}"; done
  exit 0
fi

MODE=${1:-}
# A leading tab distinguishes palette roles from icon names and paths.
# Use the same resolved and raw colours as omarchy-theme-set-templates.
if [[ -f $CURRENT/theme/colors.toml ]] && command -v omarchy-theme-icon-palette >/dev/null; then
  {
    omarchy-theme-color --file "$CURRENT/theme/colors.toml" --all
    omarchy-theme-color --file "$CURRENT/theme/colors.toml" --raw | sed 's/^/raw_/'
  } | omarchy-theme-icon-palette | while IFS=$'\t' read -r role value; do
    printf '\t%s\t%s\n' "$role" "$value"
  done
fi

if [[ $MODE == follow ]]; then
  for icon in "$CURRENT/icons"/*.svg; do name=${icon##*/}; echo "${name%.svg}"; done
fi

SET=$MODE
if [[ $MODE == own || $MODE == follow ]]; then
  SET=""
  [[ -r $CURRENT/icons.name ]] && IFS= read -r SET < "$CURRENT/icons.name"
  # No desktop set: nothing of the dock's own to draw.
  [[ $SET =~ ^[a-z0-9_][a-z0-9._+-]*$ ]] || exit 0
  OUT="${XDG_CACHE_HOME:-$HOME/.cache}/spacedock/icons/own"
  OWN_SETS="$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)/icons"
  DIRS=("$OWN_SETS/$SET")
else
  # The name is joined into paths.
  [[ $SET =~ ^[a-z0-9_][a-z0-9._+-]*$ ]] || { echo "bad set name" >&2; exit 1; }
  OUT="${XDG_CACHE_HOME:-$HOME/.cache}/spacedock/icons/$SET"
  OWN_SETS="$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)/icons"
  DIRS=("$OWN_SETS/$SET" "$OMARCHY_PATH/icons/$SET" "$USER_SETS/$SET")
fi

umask 077
mkdir -p "${OUT%/*}" || exit 1
[[ ! -L $OUT && ( ! -e $OUT || -d $OUT ) ]] || exit 1
stage=$(mktemp -d "${OUT%/*}/.stage.XXXXXX") || exit 1
src=""
trap 'rm -rf "$stage" ${src:+"$src"}' EXIT

if [[ $SET != original ]]; then
  src=$(mktemp -d) || exit 1
  for dir in "${DIRS[@]}"; do
    for icon in "$dir"/*.svg "$dir"/*.svg.tpl; do
      # A set cloned from git keeps its symlinks out, as Omarchy does.
      [[ -f $icon && ! ( -L $icon && -e $dir/.git ) ]] || continue
      name=${icon##*/}
      rm -f "$src/${name%.tpl}" "$src/${name%.tpl}.tpl"
      [[ $name != *[[:cntrl:]]* ]] || continue
      cp -- "$icon" "$src/$name" || exit 1
    done
  done
  # In Papercraft the three waves show through the disc onto the paper
  # layer. Darken that layer only in the dock's copy of the stock template.
  # Apply this when following the desktop too, but respect user artwork.
  if [[ $SET == papercraft ]]; then
    for name in spotify-client omarchy-spotify; do
      icon="$OMARCHY_PATH/icons/$SET/$name.svg.tpl"
      user="$USER_SETS/$SET/$name.svg"
      [[ -f $icon && ! -L $icon && ! -e $user && ! -e $user.tpl ]] || continue
      sed 's/{{ icon_paper }}/#121212/g' "$icon" > "$src/$name.svg.tpl" || exit 1
    done
  fi
  for icon in "$src"/*.svg; do
    [[ -s $icon ]] && mv -- "$icon" "$stage/" || exit 1
  done
  omarchy-theme-set-templates --icons "$CURRENT/theme" "$stage" "$src" >/dev/null 2>&1 || exit 1
  # The renderer can return success when a palette is missing.
  for icon in "$src"/*.svg.tpl; do
    name=${icon##*/}
    [[ -s "$stage/${name%.tpl}" ]] || exit 1
  done
  # Validate the staged set before exchanging the cache.
  # Feeding bytes to librsvg gives the document no external base URI.
  /usr/bin/python3 -BI - "$stage" "${BASH_SOURCE[0]%/*}/check-icons.qml" <<'PY' || exit 1
from pathlib import Path
import os
import sys
import gi
gi.require_version("Rsvg", "2.0")
from gi.repository import GLib, Rsvg

try:
    urls = []
    for icon in Path(sys.argv[1]).absolute().glob("*.svg"):
        if icon.is_symlink() or not icon.is_file():
            sys.exit(1)
        Rsvg.Handle.new_from_data(icon.read_bytes())
        urls.append(icon.as_uri())
    # An empty document can be valid to librsvg and unreadable to Qt.
    # Run the same Image decoder as the live dock without opening a window.
    if urls:
        os.execve("/usr/bin/qml6", ["qml6", sys.argv[2], "--", "--icons", *urls],
                  dict(os.environ, QT_QPA_PLATFORM="offscreen", QML_DISABLE_DISK_CACHE="1"))
except (GLib.Error, OSError):
    sys.exit(1)
PY
fi

# Publish in one rename. After an exchange the trap removes the previous set.
if [[ -d $OUT ]]; then
  mv -T --exchange --no-copy -- "$stage" "$OUT" || exit 1
else
  mv -T --no-copy -- "$stage" "$OUT" || exit 1
fi

for icon in "$OUT"/*.svg; do
  name=${icon##*/}
  printf '%s\t%s\n' "${name%.svg}" "$icon"
done

[[ $MODE == own || $MODE == follow ]] && exit 0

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
