#!/bin/bash
#
# Generates Curo's app icon and overlay mark from a single source image.
#
#   ./Scripts/make-app-icon.sh path/to/curo-logo.png
#
# The source should be square and at least 1024x1024 so the largest icon size is
# a downscale rather than an upscale. Transparency is preserved.
#
# The asset catalogue is checked in with unassigned slots so that a fresh clone
# builds without warnings; this script writes the images *and* the Contents.json
# that references them, keeping the two in step.
#
# Lives outside Curo/ deliberately: that directory is a filesystem-synchronized
# group, so anything placed inside it would be copied into the app bundle.

set -euo pipefail

SOURCE="${1:-}"
if [[ -z "$SOURCE" || ! -f "$SOURCE" ]]; then
    echo "usage: $0 <source-image.png>" >&2
    exit 1
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ICONSET="$ROOT/Curo/Assets.xcassets/AppIcon.appiconset"
MARKSET="$ROOT/Curo/Assets.xcassets/CuroMark.imageset"

width=$(sips -g pixelWidth "$SOURCE" | awk '/pixelWidth/ {print $2}')
height=$(sips -g pixelHeight "$SOURCE" | awk '/pixelHeight/ {print $2}')
echo "source: $SOURCE (${width}x${height})"

if [[ "$width" != "$height" ]]; then
    echo "warning: source is not square; macOS icons will be distorted" >&2
fi
if (( width < 1024 )); then
    echo "warning: source is smaller than 1024px; large icon sizes will be upscaled" >&2
fi

# Each entry is "output-name:pixel-size:size-key:scale".
icons=(
    "icon_16x16:16:16x16:1x"        "icon_16x16@2x:32:16x16:2x"
    "icon_32x32:32:32x32:1x"        "icon_32x32@2x:64:32x32:2x"
    "icon_128x128:128:128x128:1x"   "icon_128x128@2x:256:128x128:2x"
    "icon_256x256:256:256x256:1x"   "icon_256x256@2x:512:256x256:2x"
    "icon_512x512:512:512x512:1x"   "icon_512x512@2x:1024:512x512:2x"
)

icon_entries=""
for entry in "${icons[@]}"; do
    IFS=':' read -r name size key scale <<< "$entry"
    sips -s format png -z "$size" "$size" "$SOURCE" --out "$ICONSET/$name.png" >/dev/null
    [[ -n "$icon_entries" ]] && icon_entries+=",
"
    icon_entries+="    { \"filename\" : \"$name.png\", \"idiom\" : \"mac\", \"scale\" : \"$scale\", \"size\" : \"$key\" }"
done

cat > "$ICONSET/Contents.json" <<JSON
{
  "images" : [
$icon_entries
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
JSON
echo "wrote ${#icons[@]} app icon sizes + Contents.json"

# The overlay mark renders at 22pt, so 1x/2x/3x are 22/44/66 pixels.
marks=("CuroMark:22:1x" "CuroMark@2x:44:2x" "CuroMark@3x:66:3x")

mark_entries=""
for entry in "${marks[@]}"; do
    IFS=':' read -r name size scale <<< "$entry"
    sips -s format png -z "$size" "$size" "$SOURCE" --out "$MARKSET/$name.png" >/dev/null
    [[ -n "$mark_entries" ]] && mark_entries+=",
"
    mark_entries+="    { \"filename\" : \"$name.png\", \"idiom\" : \"universal\", \"scale\" : \"$scale\" }"
done

cat > "$MARKSET/Contents.json" <<JSON
{
  "images" : [
$mark_entries
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
JSON
echo "wrote ${#marks[@]} overlay mark sizes + Contents.json"

echo
echo "Now rebuild:"
echo "  DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer \\"
echo "    xcodebuild -project Curo.xcodeproj -scheme Curo -configuration Debug \\"
echo "    -derivedDataPath ./build build"
