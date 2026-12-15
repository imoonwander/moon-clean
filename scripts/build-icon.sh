#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
command -v rsvg-convert >/dev/null || { echo 'Install librsvg to rebuild the SVG icon.' >&2; exit 1; }
channel="${1:-production}"
case "$channel" in
    production) source=assets/icon/source/moon-clean-icon.svg; output=assets/icon; name=MoonClean ;;
    beta) source=assets/icon/source/moon-clean-beta-icon.svg; output=assets/icon/beta; name=MoonCleanBeta ;;
    *) echo 'Usage: build-icon.sh [production|beta]' >&2; exit 2 ;;
esac
mkdir -p "$output" .build
iconset="$PWD/.build/$name.iconset"
mkdir -p "$iconset"
raster="$PWD/.build/moon-clean-icon-source.png"
rsvg-convert -w 1024 -h 1024 "$source" -o "$raster"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$raster" --out "$iconset/icon_${size}x${size}.png" >/dev/null
    retina_size=$((size * 2))
    sips -z "$retina_size" "$retina_size" "$raster" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$output/$name.icns"
if [ "$channel" = beta ]; then
    cp "$raster" "$output/moon-clean-beta-icon-1024.png"
    for size in 16 32 64 128 256 512; do
        sips -z "$size" "$size" "$raster" --out "$output/moon-clean-beta-icon-$size.png" >/dev/null
    done
fi
echo "Built $output/$name.icns"
