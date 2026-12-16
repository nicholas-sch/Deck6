#!/bin/bash
# Packages build/Deck6.app into build/Deck6-<version>.dmg: Deck6 on the left, an Applications
# shortcut on the right, big icons, on Resources/dmg-background.png (arrow, first-open hint).
# Also copies it to build/Deck6.dmg (the release asset name, so the README's "latest" download link never changes).
# Run scripts/build-app.sh --universal first.
# Laying out the window drives Finder with AppleScript; macOS may ask once to let Terminal
# control Finder (on the build machine only). If that's refused, the DMG is still built, unarranged.
set -euo pipefail

cd "$(dirname "$0")/.."
APP="build/Deck6.app"
[ -d "$APP" ] || { echo "Missing $APP. Run scripts/build-app.sh --universal first." >&2; exit 1; }

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")"
DMG="build/Deck6-$VERSION.dmg"
RW="build/Deck6-rw.dmg"
STAGE="$(mktemp -d)"
MOUNT=""
cleanup() {
    [ -n "$MOUNT" ] && hdiutil detach "$MOUNT" -quiet 2>/dev/null || true
    rm -rf "$STAGE" "$RW"
}
trap cleanup EXIT

cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
mkdir "$STAGE/.background"
cp Resources/dmg-background.png "$STAGE/.background/background.png"
rm -f "$DMG" "$RW"
hdiutil create -volname "Deck6" -srcfolder "$STAGE" -ov -format UDRW "$RW" >/dev/null

MOUNT="$(hdiutil attach "$RW" -readwrite -noverify -noautoopen | awk -F'\t' '/\/Volumes\//{print $NF}')"
VOLNAME="$(basename "$MOUNT")"
osascript <<EOF || echo "Couldn't arrange the window (Finder automation refused?); continuing." >&2
tell application "Finder"
    tell disk "$VOLNAME"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 120, 740, 640}
        set opts to the icon view options of container window
        set arrangement of opts to not arranged
        set icon size of opts to 128
        set text size of opts to 13
        set background picture of opts to file ".background:background.png"
        set position of item "Deck6.app" of container window to {140, 150}
        set position of item "Applications" of container window to {400, 150}
        update without registering applications
        delay 1
        close
    end tell
end tell
EOF
sync
hdiutil detach "$MOUNT" -quiet
MOUNT=""
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -o "$DMG" >/dev/null
cp "$DMG" build/Deck6.dmg
echo "Built $DMG (and build/Deck6.dmg)"
