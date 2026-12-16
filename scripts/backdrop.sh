#!/bin/bash
# backdrop.sh <screen width> <screen height>: prints "r g b" (0..255), the
# average colour of the current wallpaper where the dock sits, bottom centre,
# as the shell lays it out (scaled to cover the screen). Prints nothing for a
# video, unreadable image or failed sample so the dock uses the theme colour.
set -uo pipefail
w=$1 h=$2
[[ $w =~ ^[0-9]+$ && $h =~ ^[0-9]+$ ]] || exit 1
bg_link="$HOME/.local/state/omarchy/current/background"
[[ -e $bg_link ]] || exit 0
bg=$(readlink -f "$bg_link") || exit 0
[[ -f $bg ]] || exit 0
case ${bg,,} in *.mp4|*.m4v|*.webm|*.mkv|*.mov|*.avi) exit 0 ;; esac

cache="${XDG_CACHE_HOME:-$HOME/.cache}/spacedock/backdrop"
read -r mtime size < <(stat -c '%Y %s' -- "$bg") || exit 0
(( size > 0 && size <= 64 * 1024 * 1024 )) || exit 0
key="$bg $mtime $size ${w}x$h"
if [[ -f $cache ]]; then
  { IFS= read -r cached_key; IFS= read -r cached_tone; } < "$cache"
  if [[ $cached_key == "$key" ]]; then
    printf '%s\n' "$cached_tone"
    exit 0
  fi
fi

# Apply the limits before opening the image. Never spill the pixel cache to
# disk. The address space cap also covers allocations outside that cache.
tone=$(
  ulimit -v 786432 || exit 1
  timeout -k 1s 3s magick \
    -limit thread 2 -limit time 3 -limit list-length 2 \
    -limit width 8192 -limit height 8192 -limit area 36MP \
    -limit memory 512MiB -limit map 0 -limit disk 0 \
    "$bg[0]" -thumbnail "$((w / 8))x$((h / 8))^" -gravity center -extent "$((w / 8))x$((h / 8))" \
    -gravity south -crop 50%x10%+0+0 +repage -resize '1x1!' \
    -format '%[fx:round(255*r)] %[fx:round(255*g)] %[fx:round(255*b)]' info: 2>/dev/null | head -c 12
) || exit 0
[[ $tone =~ ^[0-9]{1,3}\ [0-9]{1,3}\ [0-9]{1,3}$ ]] || exit 0
mkdir -p "${cache%/*}"
printf '%s\n%s\n' "$key" "$tone" > "$cache"
echo "$tone"
