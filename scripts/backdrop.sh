#!/bin/bash
# backdrop.sh <screen width> <screen height>: prints "r g b" (0..255), the
# average colour of the current wallpaper where the dock sits, bottom centre,
# as the shell lays it out (scaled to cover the screen). Prints nothing for a
# video or anything it cannot read. The last answer is cached by path, so a
# call for an unchanged wallpaper is only a readlink.
set -u
w=$1 h=$2
[[ $w =~ ^[0-9]+$ && $h =~ ^[0-9]+$ ]] || exit 1
bg_link="$HOME/.local/state/omarchy/current/background"
[[ -e $bg_link ]] || exit 0
bg=$(readlink -f "$bg_link") || exit 0
[[ -f $bg ]] || exit 0
case ${bg,,} in *.mp4|*.webm|*.mkv|*.mov|*.avi) exit 0 ;; esac

cache="${XDG_CACHE_HOME:-$HOME/.cache}/spacedock/backdrop"
key="$bg $(stat -c %Y "$bg") ${w}x$h"
if [[ -f $cache ]]; then
  { IFS= read -r cached_key; IFS= read -r cached_tone; } < "$cache"
  if [[ $cached_key == "$key" ]]; then
    printf '%s\n' "$cached_tone"
    exit 0
  fi
fi

tone=$(magick "$bg[0]" -thumbnail "$((w / 8))x$((h / 8))^" -gravity center -extent "$((w / 8))x$((h / 8))" \
  -gravity south -crop 50%x10%+0+0 +repage -resize '1x1!' \
  -format '%[fx:round(255*r)] %[fx:round(255*g)] %[fx:round(255*b)]' info: 2>/dev/null) || exit 0
[[ $tone =~ ^[0-9]+\ [0-9]+\ [0-9]+$ ]] || exit 0
mkdir -p "${cache%/*}"
printf '%s\n%s\n' "$key" "$tone" > "$cache"
echo "$tone"
