#!/bin/bash
# Draws leitmotif's icon (Icon.swift) and makes Icon/leitmotif.icns from it (toyl's way), and its mark for the
# menu bar (Icon/menubar.png, 18 points at twice the pixels).
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -O Icon.swift -o "$work/draw"
"$work/draw" leitmotif.png
set_dir="$work/leitmotif.iconset"
mkdir -p "$set_dir"
for s in 16 32 128 256 512; do
    sips -z $s $s leitmotif.png --out "$set_dir/icon_${s}x${s}.png" >/dev/null
    sips -z $((s * 2)) $((s * 2)) leitmotif.png --out "$set_dir/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$set_dir" -o leitmotif.icns
"$work/draw" menubar.png --mark 36
echo "Made Icon/leitmotif.icns and Icon/menubar.png"
