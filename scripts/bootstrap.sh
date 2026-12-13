#!/usr/bin/env bash
# Build TagLib as a static arm64 library and install it into Vendor/taglib/.
# Run once, or when bumping TAGLIB_TAG. Requires: git, cmake, ninja.
set -euo pipefail

TAGLIB_TAG="v2.1"          # pin; bump deliberately
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/.build/taglib-src"
OUT="$ROOT/Vendor/taglib"

for tool in git cmake ninja; do
    command -v "$tool" >/dev/null 2>&1 || { echo "error: '$tool' not found (brew install $tool)" >&2; exit 1; }
done

rm -rf "$BUILD"
# --recurse-submodules: TagLib 2.x vendors utfcpp as a submodule (3rdparty/utfcpp);
# without it the CMake configure step fails with "utfcpp not found".
git clone --depth 1 --branch "$TAGLIB_TAG" \
    --recurse-submodules --shallow-submodules \
    https://github.com/taglib/taglib.git "$BUILD"

cmake -S "$BUILD" -B "$BUILD/build" -G Ninja \
    -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
    -DCMAKE_CXX_STANDARD=17 \
    -DBUILD_SHARED_LIBS=OFF \
    -DCMAKE_INSTALL_PREFIX="$OUT"
cmake --build "$BUILD/build" --target install

echo "TagLib $TAGLIB_TAG installed to $OUT"
test -f "$OUT/lib/libtag.a" || { echo "error: libtag.a missing after install" >&2; exit 1; }
echo "Verified: $OUT/lib/libtag.a"
