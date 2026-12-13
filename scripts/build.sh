#!/usr/bin/env bash
# Generate the project and build the app (arm64, macOS).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/gen.sh"
xcodebuild \
    -project "$ROOT/Liner.xcodeproj" \
    -scheme Liner \
    -destination 'platform=macOS,arch=arm64' \
    build
