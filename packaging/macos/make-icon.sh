#!/bin/bash
# Builds assets/icons/AppIcon.icns from assets/icons/AppIcon.png (1024x1024).
set -euo pipefail
cd "$(dirname "$0")/../.."
SET=$(mktemp -d)/AppIcon.iconset; mkdir -p "$SET"
for s in 16 32 128 256 512; do
  sips -z $s $s assets/icons/AppIcon.png --out "$SET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) assets/icons/AppIcon.png --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o assets/icons/AppIcon.icns
