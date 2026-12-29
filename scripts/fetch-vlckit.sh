#!/usr/bin/env bash
set -euo pipefail

# Downloads official VideoLAN VLCKit 4.0 xcframework and extracts only the iOS device + simulator slices.
# Override the archive URL via VLCKIT_URL if you want a newer nightly build.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
DEST_DIR="$ROOT_DIR/Vendor/VLCKit.xcframework"

DEFAULT_URL="https://download.videolan.org/cocoapods/unstable/VLCKit-4.0-20260720-1538.zip"
VLCKIT_URL="${VLCKIT_URL:-$DEFAULT_URL}"

if [[ -d "$DEST_DIR/ios-arm64" && -d "$DEST_DIR/ios-arm64_x86_64-simulator" ]]; then
  echo "VLCKit.xcframework already present at $DEST_DIR"
  exit 0
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/duoplayer-vlckit.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

ARCHIVE="$TMP_DIR/VLCKit.zip"
echo "Downloading VLCKit 4.0 from:"
echo "  $VLCKIT_URL"
curl -fL --progress-bar "$VLCKIT_URL" -o "$ARCHIVE"

echo "Extracting iOS device & simulator slices..."
mkdir -p "$ROOT_DIR/Vendor"
unzip -q "$ARCHIVE" \
  "VLCKit.xcframework/Info.plist" \
  "VLCKit.xcframework/ios-arm64/*" \
  "VLCKit.xcframework/ios-arm64_x86_64-simulator/*" \
  -d "$TMP_DIR"

# Trim Info.plist so Xcode validates only the extracted iOS slices.
python3 - <<PY "$TMP_DIR/VLCKit.xcframework/Info.plist"
import plistlib, sys
path = sys.argv[1]
with open(path, "rb") as f:
    data = plistlib.load(f)
keep = {"ios-arm64", "ios-arm64_x86_64-simulator"}
data["AvailableLibraries"] = [
    lib for lib in data.get("AvailableLibraries", [])
    if lib.get("LibraryIdentifier") in keep
]
with open(path, "wb") as f:
    plistlib.dump(data, f)
PY

rm -rf "$DEST_DIR"
mv "$TMP_DIR/VLCKit.xcframework" "$DEST_DIR"
echo "Done -> $DEST_DIR"
echo "Next: run 'xcodegen generate' and open DuoPlayer.xcodeproj"
