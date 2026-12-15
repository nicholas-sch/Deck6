#!/bin/bash
# Builds build/Deck6.app and ad-hoc signs it.
#   scripts/build-app.sh             optimized build for this Mac's architecture
#   scripts/build-app.sh --universal arm64 + x86_64, merged with lipo
#   scripts/build-app.sh --run       build, quit any running Deck6, open the new app
#
# Compiles with swiftc directly: SwiftPM 5.8 fails on a Command Line Tools-only install
# ("unable to lookup item 'PlatformPath'"). Package.swift is kept for machines with Xcode.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
OUT="$ROOT/build"
APP="$OUT/Deck6.app"
MIN_MACOS="13.0"

UNIVERSAL=0
RUN=0
for arg in "$@"; do
  case "$arg" in
    --universal) UNIVERSAL=1 ;;
    --run) RUN=1 ;;
    *) echo "Unknown option: $arg" >&2; exit 1 ;;
  esac
done

SDK="$(xcrun --sdk macosx --show-sdk-path)"
HOST_ARCH="$(uname -m)"
if [ "$UNIVERSAL" = 1 ]; then ARCHS="arm64 x86_64"; else ARCHS="$HOST_ARCH"; fi

mkdir -p "$OUT"
BINS=()
for arch in $ARCHS; do
  echo "Compiling $arch…"
  swiftc -O -whole-module-optimization \
    -target "$arch-apple-macos$MIN_MACOS" -sdk "$SDK" \
    -module-name Deck6 \
    "$ROOT"/Sources/Deck6/*.swift \
    -o "$OUT/Deck6-$arch"
  BINS+=("$OUT/Deck6-$arch")
done

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create -output "$APP/Contents/MacOS/Deck6" "${BINS[@]}"

# App icon: Resources/AppIcon.icns is rebuilt from Resources/AppIcon-1024.png (sips + iconutil)
# whenever the PNG is newer. The PNG already has the macOS shape and shadow: no masking here.
ICON_PNG="$ROOT/Resources/AppIcon-1024.png"
ICNS="$ROOT/Resources/AppIcon.icns"
if [ -f "$ICON_PNG" ] && { [ ! -f "$ICNS" ] || [ "$ICON_PNG" -nt "$ICNS" ]; }; then
  echo "Making AppIcon.icns…"
  ICONSET="$OUT/AppIcon.iconset"
  rm -rf "$ICONSET"
  mkdir -p "$ICONSET"
  for size in 16 32 128 256 512; do
    sips -z $size $size "$ICON_PNG" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) "$ICON_PNG" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$ICNS"
  rm -rf "$ICONSET"
fi

cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
if [ -f "$ICNS" ]; then
  cp "$ICNS" "$APP/Contents/Resources/AppIcon.icns"
fi

codesign --force --sign - "$APP" >/dev/null
echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/Deck6"))"

if [ "$RUN" = 1 ]; then
  pkill -x Deck6 2>/dev/null || true
  sleep 0.5
  open "$APP"
fi
