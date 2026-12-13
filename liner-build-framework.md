# Build Framework & Scaffold — Native macOS Tag Editor

A starting framework for **Claude Code** to begin constructing the app described in `liner-requirements.md`. This document defines the tech stack, repository layout, starter scaffold files, build tooling, and a phased roadmap with verification gates.

**Scope locks (decided):**
- Apple Silicon only — **arm64**, no universal binary (PLT-02).
- Minimum OS — **macOS 15 Sequoia** (PLT-03).
- Direct distribution, **unsigned / ad-hoc only**, no notarization (PLT-04/05).

---

## 0. Read This First — Build Environment Reality

> **A macOS GUI app cannot be built inside a Linux container.** SwiftUI/AppKit, the macOS SDK, `codesign`, and `.app` bundling exist only on macOS. The build/run/test loop for the app **must** run on the M-series Mac host where Claude Code is running natively.

What this means for the standing "work in containers" preference:

| Work | Where it runs | Why |
|------|---------------|-----|
| App build, run, UI tests, packaging | **Mac host** (required) | Needs Apple SDK + Xcode toolchain + codesign |
| TagLib link & tag-engine tests | **Mac host** | Links native macOS dylib/static lib |
| `MetaCore` logic tests (pattern engine, actions, parsing) | **Mac host *or* Linux container** | Framework-free, portable Swift — `swift test` runs on the Linux toolchain too |
| Linting, formatting, git hygiene, CI of `MetaCore` | Container OK | No Apple frameworks involved |

The architecture deliberately isolates all portable logic in `MetaCore` so the container-friendly slice is as large as it can be. Everything that touches the screen or the audio files needs the Mac. Plan accordingly.

---

## 1. Tech Stack

| Concern | Decision | Notes |
|--------|----------|-------|
| Language | **Swift 6**, strict concurrency on | Sequoia floor makes this the baseline |
| UI | **SwiftUI** shell + **AppKit interop** for the file list | See §4 table decision |
| Tag engine | **TagLib 2.x** (C++17) behind a thin **C facade** | TagLib covers every required format/tag type |
| Swift↔native bridge | C facade (`extern "C"`) imported via module map | Robust for an agent; avoids STL-in-Swift interop pitfalls |
| Audio metadata fallback | `AVFoundation` for *read-only* probing if ever needed | Not used for writing |
| Networking | `URLSession` clients | Discogs / MusicBrainz |
| Project generation | **XcodeGen** (`project.yml` → `.xcodeproj`) | Text manifest the agent can edit & regenerate |
| Package layout | Local **SwiftPM** package for logic targets | `swift test`-able; app target depends on it |
| Build driver | `xcodebuild` (+ `make` wrappers) | Headless, scriptable |
| Min deployment | `macOS 15.0`, `ARCHS = arm64` | Enforced in `project.yml` |

**Why a C facade over TagLib rather than direct Swift/C++ interop:** Swift 6 *can* import C++ directly, but TagLib's API leans on `TagLib::String`, `ByteVector`, STL containers, and manual object lifetimes (`FileRef`, `ID3v2::Tag*` downcasts). A narrow hand-written C facade gives a stable ABI, predictable memory ownership, and a surface that's trivial to unit-test and mock. Direct C++ interop remains a valid future option if the facade becomes a bottleneck.

---

## 2. Repository Layout

```
liner/
├── CLAUDE.md                  # Agent operating instructions (see §6)
├── Makefile                   # bootstrap / gen / build / test / run / fmt
├── README.md
├── .gitignore
├── .swiftformat
├── project.yml                # XcodeGen manifest → Liner.xcodeproj
│
├── scripts/
│   ├── bootstrap.sh           # build TagLib static lib into Vendor/
│   ├── gen.sh                 # run xcodegen
│   ├── build.sh               # xcodebuild (arm64, macOS)
│   ├── test.sh                # swift test + xcodebuild test
│   └── package.sh             # ad-hoc sign + make .dmg
│
├── Vendor/
│   └── taglib/                # built artifacts: lib/libtag.a, include/  (gitignored)
│
├── Packages/
│   └── Core/                  # local SwiftPM package
│       ├── Package.swift
│       └── Sources/
│       │   ├── TagKitC/       # C facade over TagLib (.cpp + module map)
│       │   │   ├── include/TagKitC.h
│       │   │   ├── include/module.modulemap
│       │   │   └── TagKitC.cpp
│       │   ├── TagKit/        # Swift-safe wrapper over TagKitC  (the tag engine)
│       │   ├── MetaCore/      # PORTABLE logic: models, pattern engine, actions
│       │   └── TagSources/    # Discogs / MusicBrainz clients + TagSource protocol
│       └── Tests/
│           ├── MetaCoreTests/         # container-runnable
│           ├── TagKitTests/           # Mac-only (links TagLib, uses fixtures)
│           └── TagSourcesTests/
│
├── App/
│   ├── LinerApp.swift        # @main App, scene, DI
│   ├── Info.plist
│   ├── Assets.xcassets/
│   └── Features/
│       ├── FileList/          # table view + view model (AppKit-backed table)
│       ├── TagPanel/          # inspector for selected file(s)
│       ├── CoverArt/
│       ├── Rename/            # Tag → Filename
│       ├── ImportFromName/    # Filename → Tag
│       ├── ActionGroups/
│       ├── TagSourcesUI/
│       └── Preferences/
│
└── Fixtures/                  # one tiny sample file per supported format (tests)
    ├── sample.mp3  sample.flac  sample.m4a  sample.ogg  ...
```

**Module dependency direction (no cycles):**

```
TagKitC  ──►  (TagLib static lib)
TagKit   ──►  TagKitC
MetaCore ──►  (nothing — pure, portable)
TagSources ──► MetaCore
App      ──►  TagKit, MetaCore, TagSources
```

---

## 3. Starter Scaffold Files

These are **seed files** — minimal, real shapes meant to compile once TagLib is vendored and the project is generated. Claude Code must verify them on first build (§5) and flesh them out per the roadmap (§7). Pin the exact TagLib tag during bootstrap.

### 3.1 `project.yml` (XcodeGen)

```yaml
name: Liner
options:
  bundleIdPrefix: app.local.liner
  deploymentTarget:
    macOS: "15.0"
  createIntermediateGroups: true
settings:
  base:
    ARCHS: arm64
    SWIFT_VERSION: "6.0"
    SWIFT_STRICT_CONCURRENCY: complete
    DEAD_CODE_STRIPPING: YES
    CODE_SIGN_IDENTITY: "-"          # ad-hoc (PLT-05)
    CODE_SIGN_STYLE: Manual
packages:
  Core:
    path: Packages/Core
targets:
  Liner:
    type: application
    platform: macOS
    sources: [App]
    info:
      path: App/Info.plist
      properties:
        LSMinimumSystemVersion: "15.0"
        CFBundleDisplayName: Liner
    dependencies:
      - package: Core
        product: TagKit
      - package: Core
        product: MetaCore
      - package: Core
        product: TagSources
    settings:
      base:
        # Link the vendored TagLib static lib
        LIBRARY_SEARCH_PATHS: ["$(SRCROOT)/Vendor/taglib/lib"]
        HEADER_SEARCH_PATHS: ["$(SRCROOT)/Vendor/taglib/include"]
        OTHER_LDFLAGS: ["-ltag", "-lz"]
        CLANG_CXX_LANGUAGE_STANDARD: "c++17"
```

### 3.2 `Packages/Core/Package.swift`

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Core",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "TagKit", targets: ["TagKit"]),
        .library(name: "MetaCore", targets: ["MetaCore"]),
        .library(name: "TagSources", targets: ["TagSources"]),
    ],
    targets: [
        // C facade over TagLib. Header search/link flags are injected by the
        // app project; for `swift test` of TagKit on the Mac, point these at Vendor/.
        .target(
            name: "TagKitC",
            cSettings: [.headerSearchPath("../../../Vendor/taglib/include")],
            cxxSettings: [.headerSearchPath("../../../Vendor/taglib/include")]
        ),
        .target(name: "TagKit", dependencies: ["TagKitC"]),
        .target(name: "MetaCore"),                 // PORTABLE — no deps
        .target(name: "TagSources", dependencies: ["MetaCore"]),

        .testTarget(name: "MetaCoreTests", dependencies: ["MetaCore"]),
        .testTarget(name: "TagKitTests", dependencies: ["TagKit"]),
        .testTarget(name: "TagSourcesTests", dependencies: ["TagSources"]),
    ]
)
```

### 3.3 `Packages/Core/Sources/TagKitC/include/TagKitC.h` (facade surface)

```c
#ifndef TAGKITC_H
#define TAGKITC_H
#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct TKFile TKFile;

// Open / close. Returns NULL on failure.
TKFile *tk_open(const char *path);
void    tk_close(TKFile *f);

// Generic key/value access over TagLib's unified property map.
// Caller frees returned strings with tk_free_string / arrays with tk_free_strings.
char  **tk_property(TKFile *f, const char *key, size_t *out_count); // multi-value
bool    tk_set_property(TKFile *f, const char *key, const char *const *values, size_t count);
char  **tk_all_keys(TKFile *f, size_t *out_count);

// Cover art (first picture). Data is heap-allocated; free with tk_free_bytes.
unsigned char *tk_cover(TKFile *f, size_t *out_len, char **out_mime);
bool           tk_set_cover(TKFile *f, const unsigned char *data, size_t len, const char *mime);
bool           tk_remove_cover(TKFile *f);

// Persist changes to disk. Returns false on failure.
bool tk_save(TKFile *f);

void tk_free_string(char *s);
void tk_free_strings(char **a, size_t count);
void tk_free_bytes(unsigned char *b);

#ifdef __cplusplus
}
#endif
#endif
```

### 3.4 `Packages/Core/Sources/TagKitC/include/module.modulemap`

```
module TagKitC {
    header "TagKitC.h"
    export *
}
```

> `TagKitC.cpp` implements the above against TagLib's `FileRef`, `PropertyMap`, and the 2.x unified complex-properties API for pictures. Keep it thin: translate C strings ↔ `TagLib::String` (UTF-8), and own all heap allocations on the C side. This is M1 work.

### 3.5 `App/LinerApp.swift` (minimal launchable shell)

```swift
import SwiftUI

@main
struct LinerApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .windowToolbarStyle(.unified)
        .commands { /* file open, actions menus — M2+ */ }
    }
}

struct ContentView: View {
    var body: some View {
        Text("Liner — scaffold")
            .frame(minWidth: 900, minHeight: 600)
    }
}
```

### 3.6 Entitlements (none)

There is no entitlements file: with no App Sandbox (direct, unsigned distribution) it would
hold no keys. Add `App/Liner.entitlements`, and `entitlements:` in `project.yml`, only when
a key is needed.

### 3.7 `scripts/bootstrap.sh` (vendor TagLib statically)

```bash
#!/usr/bin/env bash
set -euo pipefail
TAGLIB_TAG="v2.3.2"        # pin; bump deliberately (2.2+ reads Matroska/WebM)
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/.build/taglib-src"
OUT="$ROOT/Vendor/taglib"

rm -rf "$BUILD" && git clone --depth 1 --branch "$TAGLIB_TAG" \
  https://github.com/taglib/taglib.git "$BUILD"

cmake -S "$BUILD" -B "$BUILD/build" -G Ninja \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
  -DCMAKE_CXX_STANDARD=17 \
  -DBUILD_SHARED_LIBS=OFF \
  -DCMAKE_INSTALL_PREFIX="$OUT"
cmake --build "$BUILD/build" --target install
echo "TagLib installed to $OUT"
```

### 3.8 `Makefile`

```make
.PHONY: bootstrap gen build test run fmt clean
bootstrap: ; ./scripts/bootstrap.sh
gen:       ; xcodegen generate
build: gen ; xcodebuild -project Liner.xcodeproj -scheme Liner \
             -destination 'platform=macOS,arch=arm64' build
test:      ; swift test --package-path Packages/Core   # add xcodebuild test in M3
run: build ; open "$$(xcodebuild -project Liner.xcodeproj -scheme Liner \
             -showBuildSettings | awk '/CODESIGNING_FOLDER_PATH/{print $$3}')"
fmt:       ; swiftformat .
clean:     ; rm -rf .build DerivedData Liner.xcodeproj Vendor/taglib
```

### 3.9 `.gitignore`

```
.build/
DerivedData/
Liner.xcodeproj/
Vendor/taglib/
*.xcuserstate
.DS_Store
```

---

## 4. Key Architecture Decisions

**File list table (LIB-03 / EDIT-03 — highest UI risk).** The file list is a dense, inline-editable, custom-column table over potentially thousands of rows. Start behind a `FileListView` protocol with an **`NSTableView`-backed `NSViewRepresentable`** implementation, since AppKit remains the reliable choice for high-density editable tables. A SwiftUI `Table` variant may be prototyped behind the same protocol, but treat AppKit as the default so inline editing and column customization aren't blocked by SwiftUI limitations.

**Concurrency (NFR-01).** Wrap the tag engine in an `actor TagStore` so all TagLib I/O is off the main thread. Domain models are `Sendable` value types. Batch operations use `withTaskGroup` with bounded concurrency. Strict concurrency is on from day one (cheaper than retrofitting).

**Atomic writes (NFR-02).** The engine never writes a user's file in place destructively. Pattern: operate on a temp copy, then `FileManager.replaceItemAt` to swap atomically. Always round-trip unknown tags (FMT-03) — the facade reads/writes via TagLib's full property map and preserves frames it doesn't surface.

**Pattern engine (REN/IMP/CPY/NUM/QA/AG share it).** One placeholder+expression parser in `MetaCore`, framework-free, drives renaming, filename import, tag→tag copy, numbering, quick actions, and action groups. This is the single most reused component and the largest container-testable surface — build it test-first.

**Dependency injection.** Constructor-inject services (`TagStore`, `TagSource`s, file system) into view models so features are unit-testable and the AppKit/SwiftUI seam stays swappable.

---

## 5. Verification Discipline (per the "check your work" preference)

Claude Code must not report a task complete until the relevant gate passes:

- After scaffold / any project change: `make build` produces a launchable `.app`.
- After logic changes: `make test` is green (`swift test` on `MetaCore` at minimum).
- After engine changes: round-trip test reads then writes then re-reads a fixture and asserts equality, including a **preserve-unknown-frames** assertion.
- Before committing: `make fmt`; reference requirement IDs (e.g. `EDIT-02`) in the commit message.
- Container note: `MetaCoreTests` may be run in a Linux container for speed, but anything touching `TagKit`, the app, or fixtures must be verified on the Mac host before "done."

---

## 6. `CLAUDE.md` (save at repo root)

```markdown
# Liner — Agent Instructions

## What this is
Native macOS tag editor (Mp3tag-style). Requirements live in
`liner-requirements.md`. Build framework in
`liner-build-framework.md`.

## Hard scope locks
- Apple Silicon only (arm64). Do NOT add x86_64 or universal settings.
- Minimum OS macOS 15 Sequoia. Do NOT add availability checks below 15.
- Unsigned / ad-hoc signing only. Do NOT add Developer ID, notarization,
  or App Sandbox without an explicit instruction.

## Build environment
- The app MUST be built and run on this macOS host. It CANNOT be built in a
  Linux container (SwiftUI/AppKit + macOS SDK + codesign are macOS-only).
- `MetaCore` is framework-free and may be tested with `swift test` in a
  container, but anything touching TagKit / the app / fixtures is Mac-only.

## Commands
- `make bootstrap`  build & vendor TagLib (run once / on version bump)
- `make build`      generate project + build the app (arm64, macOS)
- `make test`       run logic tests
- `make run`        build and launch the app
- `make fmt`        format

## Conventions
- Swift 6, strict concurrency complete. No data races; models are Sendable.
- Tag engine I/O only via the `TagStore` actor; never block the main thread.
- File writes are atomic (temp + replaceItemAt). Never drop unknown tag frames.
- No force-unwraps in TagKit / MetaCore. Prefer typed errors.
- Keep TagKitC thin; own all C-side allocations; UTF-8 everywhere.
- Reference requirement IDs in commits (e.g. "EDIT-02: mixed-value editing").

## Definition of done
A task is done only when its phase gate in the build framework §5 passes on
this Mac host — not when it compiles in a container.
```

---

## 7. Phased Roadmap

Each phase is small, ordered by dependency, mapped to requirement IDs, with a gate. Build in order.

| Phase | Goal | Requirement IDs | Gate |
|------|------|-----------------|------|
| **M0 Foundation** | Repo scaffold, `bootstrap` vendors TagLib, XcodeGen project builds an empty window, CI for `MetaCore`. | PLT-01..05, NFR-06/09, DIST-* | `make build` launches an empty window; `make test` green |
| **M1 Tag engine** | `TagKitC` + `TagKit`: read all formats' tags + cover art; write path with atomic save + preserve-unknown. | FMT-01..04, TAG-01..07, ART-01, NFR-02 | Round-trip + preserve-unknown tests pass on a fixture per format |
| **M2 File list (read)** | Open folder/drag-drop, display sortable table, custom columns. | LIB-01..06, CST-01, CST-03 | Open a folder, see files, add/reorder columns |
| **M3 Editing** | Tag panel + inline edit, batch + mixed-value handling, save, undo/redo. | EDIT-01..06, CST-02, CST-04, NFR-03 | Edit + save round-trips; mixed-value overwrite verified |
| **M4 Cover art** | Add/replace/remove art; multi-image where supported; extract. | ART-02..05 | Set/clear art round-trips through the engine |
| **M5 Pattern engine + transforms** | `MetaCore`: placeholder/expr parser → rename, filename-import, tag→tag, numbering, quick actions. | REN-*, IMP-*, CPY-*, NUM-*, QA-* | Preview correctness + filename sanitization tests (container-runnable) |
| **M6 Action groups** | Compose actions into reusable, persisted workflows. | AG-01..05 | Define group, apply to selection, persists across launch |
| **M7 Online tag sources** | Discogs + MusicBrainz lookup/import + cover; custom-source protocol; album→track matching. | SRC-01..06 | Match a release to a folder and apply per-track |
| **M8 Polish & ship** | Accessibility, localization scaffolding, `.dmg` packaging, ad-hoc sign, Gatekeeper install docs. | NFR-04/05/07/08, DIST-01..04 | `make package` yields an installable, ad-hoc-signed `.dmg` |

**Suggested first commands for Claude Code (M0):**
1. Create the repo tree and seed files from §3.
2. `make bootstrap` (verify `Vendor/taglib/lib/libtag.a` and headers exist).
3. `make build` (empty window must launch).
4. `make test` (add one trivial `MetaCore` test to prove the test path).
5. Commit: `M0: project scaffold, TagLib vendored, empty app builds`.

---

## 8. Risks & Open Items

- **TagLib static link flags.** `OTHER_LDFLAGS` may need `-lz` and possibly `-framework CoreFoundation`; resolve empirically at M0/M1. Pin the TagLib tag and record it.
- **SwiftUI `Table` vs AppKit.** Decided AppKit-first to de-risk inline editing; revisit only if a SwiftUI prototype clearly meets LIB/EDIT needs.
- **Discogs/MusicBrainz auth & rate limits (SRC-06).** Needs API tokens and polite rate limiting; design the `TagSource` protocol before wiring either provider.
- **WAV/AIFF tag conventions.** Tagging support varies (ID3 chunk vs INFO); verify per-format behavior with fixtures in M1.
- **Container preference.** Only `MetaCore` is container-buildable. If full-container builds are a hard requirement, that conflicts with shipping a native macOS GUI app and should be reconsidered.
