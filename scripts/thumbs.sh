#!/bin/bash
# thumbs.sh <cache dir> <size> [<kind> <key> <path>]...: prints the key of
# each thumbnail that is ready, the cached ones at once, then each one as it
# is made, in the order given. kind is "image" (vips) or "video".
set -u
dir=$1 size=$2; shift 2
mkdir -p "$dir/kinds"

# Kind icons drawn once by librsvg: Qt's SVG renderer gets some of Adwaita's
# masks and clip paths wrong (black squares, cut shapes).
for svg in /usr/share/icons/Adwaita/scalable/mimetypes/*.svg; do
  png="$dir/kinds/$(basename "$svg" .svg).png"
  [[ -s $png ]] || rsvg-convert -w "$size" -h "$size" -o "$png" "$svg" 2>/dev/null
done

# Thumbnails older than two months go; those still needed are made again.
find "$dir" -maxdepth 1 \( -name '*.png' -o -name '*.fail' \) -mtime +60 -delete 2>/dev/null

make() {
  local kind=$1 key=$2 path=$3 tmp="$dir/.$2.$$.png"
  if [[ $kind == video ]]; then
    ffmpegthumbnailer -i "$path" -o "$tmp" -s "$size" -c png >/dev/null 2>&1
  else
    VIPS_CONCURRENCY=1 vipsthumbnail "$path" --size "${size}x${size}" -o "$tmp" >/dev/null 2>&1
  fi
  # A file that cannot be read is marked, so it is not tried on every open.
  if [[ -s $tmp ]] && mv -f "$tmp" "$dir/$key.png"; then echo "$key"
  else rm -f "$tmp"; : > "$dir/$key.fail"; fi
}

todo=()
while (( $# >= 3 )); do
  if [[ -s $dir/$2.png ]]; then echo "$2"
  elif [[ ! -e $dir/$2.fail ]]; then todo+=("$1" "$2" "$3"); fi
  shift 3
done

max=$(nproc)
for ((i = 0; i < ${#todo[@]}; i += 3)); do
  while (( $(jobs -rp | wc -l) >= max )); do wait -n; done
  make "${todo[i]}" "${todo[i+1]}" "${todo[i+2]}" &
done
wait
