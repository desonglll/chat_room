#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC_ICON="${1:-$ROOT_DIR/../packages/web/public/pwa-512.png}"

if [ ! -f "$SRC_ICON" ]; then
  echo "Source icon not found: $SRC_ICON" >&2
  exit 1
fi

# iOS 1024x1024 universal AppIcon
sips -z 1024 1024 "$SRC_ICON" --out "$ROOT_DIR/ios/App/App/Assets.xcassets/AppIcon.appiconset/AppIcon-512@2x.png" >/dev/null

# Android launcher densities (legacy + round + adaptive foreground)
for spec in "mdpi:48:108" "hdpi:72:162" "xhdpi:96:216" "xxhdpi:144:324" "xxxhdpi:192:432"; do
  IFS=':' read -r density icon_px fg_px <<<"$spec"
  dir="$ROOT_DIR/android/app/src/main/res/mipmap-$density"
  mkdir -p "$dir"
  sips -z "$icon_px" "$icon_px" "$SRC_ICON" --out "$dir/ic_launcher.png" >/dev/null
  sips -z "$icon_px" "$icon_px" "$SRC_ICON" --out "$dir/ic_launcher_round.png" >/dev/null
  sips -z "$fg_px" "$fg_px" "$SRC_ICON" --out "$dir/ic_launcher_foreground.png" >/dev/null
done

echo "Synced Echo Chat app icons for iOS & Android from $SRC_ICON"
