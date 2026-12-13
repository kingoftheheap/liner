#!/usr/bin/env bash
# Run the portable logic tests (MetaCore) via SwiftPM.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
swift test --package-path "$ROOT/Packages/Core" "$@"
