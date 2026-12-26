#!/bin/bash
# Rebuild application assets from the official, read-only exported artwork.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
EXPORTS="${1:-$ROOT/curo logos/curo logo exports}"
DEFAULT="$EXPORTS/Untitled-iOS-Default-1024@1x.png"
DARK="$EXPORTS/Untitled-iOS-Dark-1024@1x.png"
for source in "$DEFAULT" "$DARK"; do
    [[ -f "$source" ]] || { echo "Missing export: $source" >&2; exit 1; }
    [[ $(sips -g pixelWidth "$source" | awk '/pixelWidth/ {print $2}') == 1024 ]] || exit 1
    [[ $(sips -g pixelHeight "$source" | awk '/pixelHeight/ {print $2}') == 1024 ]] || exit 1
done
ICONSET="$ROOT/Curo/Assets.xcassets/AppIcon.appiconset"
MARKSET="$ROOT/Curo/Assets.xcassets/CuroMark.imageset"
# Preserve the artwork with only the transparent inset needed by macOS icons.
xcrun swift -module-cache-path "${TMPDIR:-/tmp}/curo-branding-swift-cache" "$ROOT/Scripts/render-mac-icon.swift" "$DEFAULT" "$ICONSET"
# Single-scale originals keep enough detail for the largest in-app use (64pt).
cp "$DEFAULT" "$MARKSET/CuroMark.png"
cp "$DARK" "$MARKSET/CuroMark-Dark.png"
cat > "$MARKSET/Contents.json" <<'JSON'
{
  "images": [
    { "filename": "CuroMark.png", "idiom": "universal" },
    { "filename": "CuroMark-Dark.png", "idiom": "universal", "appearances": [{ "appearance": "luminosity", "value": "dark" }] }
  ],
  "info": { "author": "xcode", "version": 1 },
  "properties": { "template-rendering-intent": "original" }
}
JSON
