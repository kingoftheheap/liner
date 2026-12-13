#!/usr/bin/env bash
# Run the app-level integration tests (LinerTests) via xcodebuild. These drive the
# real LibraryModel end-to-end; the portable logic is covered by `make test`.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/gen.sh"
xcodebuild \
    -project "$ROOT/Liner.xcodeproj" \
    -scheme Liner \
    -destination 'platform=macOS,arch=arm64' \
    test
