#!/usr/bin/env bash
# Build a Release Liner.app and package it as dist/Liner.dmg with a drag-to-Applications
# layout (DIST-03, NFR-09). Unsigned path: Xcode's ad-hoc signature (PLT-05), no
# notarization; the script only verifies that signature.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED="$ROOT/DerivedData"
APP="$DERIVED/Build/Products/Release/Liner.app"
DMG="$ROOT/dist/Liner.dmg"

# The TagLib clone bootstrap.sh built from must be the pinned tag, and the notices must
# name that version, before anything is built (see the source archive at the end).
TAGLIB_SRC="$ROOT/.build/taglib-src"
TAGLIB_TAG="$(sed -n 's/^TAGLIB_TAG="\([^"]*\)".*/\1/p' "$ROOT/scripts/bootstrap.sh")"
BUILT_TAG="$(git -C "$TAGLIB_SRC" describe --tags --exact-match 2>/dev/null || true)"
if [ "$BUILT_TAG" != "$TAGLIB_TAG" ]; then
    echo "error: $TAGLIB_SRC is '${BUILT_TAG:-missing}', not $TAGLIB_TAG; run make bootstrap" >&2
    exit 1
fi
TAGLIB_NAME="taglib-${TAGLIB_TAG#v}"
for line in "TagLib ${TAGLIB_TAG#v}" "$TAGLIB_NAME-source.tar.gz"; do
    grep -qF "$line" "$ROOT/THIRD-PARTY-NOTICES.txt" \
        || { echo "error: THIRD-PARTY-NOTICES.txt doesn't name '$line'" >&2; exit 1; }
done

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

# The source of the TagLib built into the app, utfcpp included, unmodified: the clone
# bootstrap.sh built from, so the archive matches the library exactly. Releases attach
# it next to the .dmg (LGPL 2.1 section 6, GPL-3.0 section 6).
TAGLIB_TAR="$ROOT/dist/$TAGLIB_NAME-source.tar"
rm -f "$TAGLIB_TAR" "$TAGLIB_TAR.gz"
git -C "$TAGLIB_SRC" archive --format=tar --prefix="$TAGLIB_NAME/" -o "$TAGLIB_TAR" HEAD
git -C "$TAGLIB_SRC" submodule foreach --quiet \
    "git archive --format=tar --prefix=\"$TAGLIB_NAME/\$sm_path/\" -o \"$STAGE/sub.tar\" HEAD \
     && tar -rf \"$TAGLIB_TAR\" @\"$STAGE/sub.tar\""
gzip -9n "$TAGLIB_TAR"
echo "Packaged $TAGLIB_TAR.gz"
