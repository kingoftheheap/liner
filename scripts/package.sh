#!/usr/bin/env bash
# Build a Release Liner.app and package it as dist/Liner.dmg with a drag-to-Applications
# layout (DIST-03, NFR-09). Unsigned path: Xcode's ad-hoc signature (PLT-05), no
# notarization; the script only verifies that signature.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED="$ROOT/DerivedData"
APP="$DERIVED/Build/Products/Release/Liner.app"
DMG="$ROOT/dist/Liner.dmg"

"$ROOT/scripts/gen.sh"
xcodebuild \
    -project "$ROOT/Liner.xcodeproj" \
    -scheme Liner \
    -configuration Release \
    -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$DERIVED" \
    build
codesign --verify --deep --strict "$APP"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Liner.app"
ln -s /Applications "$STAGE/Applications"
# The licence texts sit next to the app in the disk image too.
cp "$ROOT/LICENSE" "$STAGE/LICENSE.txt"
cp "$ROOT/THIRD-PARTY-NOTICES.txt" "$STAGE/THIRD-PARTY-NOTICES.txt"

mkdir -p "$(dirname "$DMG")"
rm -f "$DMG"
hdiutil create -volname Liner -srcfolder "$STAGE" -format UDZO -fs HFS+ "$DMG"
echo "Packaged $DMG"
