#!/bin/bash
# Packages build/Deck6.app into build/Deck6-<version>.dmg with an Applications shortcut.
# Run scripts/build-app.sh --universal first.
set -euo pipefail

cd "$(dirname "$0")/.."
APP="build/Deck6.app"
[ -d "$APP" ] || { echo "Missing $APP. Run scripts/build-app.sh --universal first." >&2; exit 1; }

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")"
DMG="build/Deck6-$VERSION.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "Deck6" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
echo "Built $DMG"
