#!/bin/bash
# thumbs.sh <cache dir> <size> [<kind> <key> <path>]...: prints the key of
# each thumbnail that is ready, the cached ones at once, then each one as it
# is made, in the order given. kind is "image" (vips) or "video".
set -u
(( $# >= 5 )) || exit 0
dir=$1 size=$2; shift 2
mkdir -p "$dir"
# Kind icons were once drawn here; they are theme glyphs now.
[[ -d $dir/kinds ]] && rm -rf "$dir/kinds"

# Prune thumbnails older than two months at most once a day.
stamp="$dir/.pruned"
if [[ ! -f $stamp ]] || [[ -n $(find "$stamp" -mtime +0 2>/dev/null) ]]; then
  find "$dir" -maxdepth 1 \( -name '*.png' -o -name '*.fail' \) -mtime +60 -delete 2>/dev/null
  : > "$stamp"
fi

make() {
  local kind=$1 key=$2 path=$3 tmp="$dir/.$2.$$.png"
  if [[ $kind == video ]]; then
    nice -n 10 ffmpegthumbnailer -i "$path" -o "$tmp" -s "$size" -c png >/dev/null 2>&1
  else
    VIPS_CONCURRENCY=1 nice -n 10 vipsthumbnail "$path" --size "${size}x${size}" -o "$tmp" >/dev/null 2>&1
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

(( ${#todo[@]} )) || exit 0

cpus=$(nproc)
max=$(( cpus / 2 ))
(( max < 2 )) && max=2
(( max > 4 )) && max=4
for ((i = 0; i < ${#todo[@]}; i += 3)); do
  while (( $(jobs -rp | wc -l) >= max )); do wait -n; done
  make "${todo[i]}" "${todo[i+1]}" "${todo[i+2]}" &
done
wait
