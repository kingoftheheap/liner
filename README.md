# Liner

[![CI](https://github.com/kingoftheheap/liner/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/kingoftheheap/liner/actions/workflows/ci.yml)

A native macOS tag editor (Mp3tag-style) for Apple Silicon. Edits tags and cover art in
16 formats, including MP3, M4A/M4B, FLAC, OGG/Opus, WAV and AIFF, through one interface.

- **Requirements:** [`liner-requirements.md`](liner-requirements.md) (every feature carries a traceable ID)
- **Build framework & roadmap:** [`liner-build-framework.md`](liner-build-framework.md)
- **Agent instructions:** [`CLAUDE.md`](CLAUDE.md)

## Install

1. Download `Liner.dmg` from the
   [latest release](https://github.com/kingoftheheap/liner/releases/latest), open it, and
   drag **Liner** onto **Applications**.
2. Open Liner from Applications. macOS blocks it the first time; close that message.
3. Open **System Settings ▸ Privacy & Security**, scroll to **Security**, and click
   **Open Anyway** next to the message about Liner. Confirm with your password or Touch ID.
4. Open Liner again and choose **Open Anyway**. From then on it opens normally.

Why: Liner is unsigned (ad-hoc signed, not notarized), because notarization needs a paid
Apple Developer membership. macOS blocks any downloaded app that isn't notarized until you
allow it once. Liner needs macOS 15, where Control-click ▸ Open no longer gets past this
block; System Settings (or the Terminal command below) is the way through.

Advanced: instead of steps 2–4 you can remove the download flag in Terminal with
`xattr -dr com.apple.quarantine /Applications/Liner.app`. If macOS still won't open
Liner, or says it is damaged, clear all of its extended attributes instead:
`xattr -cr /Applications/Liner.app`.

What these commands do: macOS keeps small labels next to a file, separate from its
contents, called extended attributes. When you download a file, macOS labels it as coming
from the internet ("quarantine"), and that label is what makes macOS stop the app and ask.
- `xattr -dr com.apple.quarantine /Applications/Liner.app` removes that one label from
  Liner and the files inside it.
- `xattr -cr /Applications/Liner.app` removes all such labels from Liner and the files
  inside it that macOS lets you remove: also, for example, the record of the web address
  it was downloaded from, and any Finder color tags you gave it. (macOS keeps one it
  protects, `com.apple.provenance`.)

Either command:
- changes only Liner, not your Mac's security settings or any other app;
- doesn't change Liner's program code, settings or your music files (every file in the
  app stays byte-for-byte the same, and its signature still checks out);
- has the same result as **Open Anyway** in System Settings: macOS stops asking about
  Liner.

Like Open Anyway, it tells macOS to trust Liner without checking it, so use it only on a
copy you downloaded from this project's GitHub Releases page.

To build the `.dmg` yourself: `make bootstrap` once, then `make package` (writes `dist/Liner.dmg`).

## Status

**M0–M7 complete; M8 (polish & ship) under way, with its gate met: `make package` builds
an installable, ad-hoc-signed `.dmg`.** What works today:

- **Tags:** read and write tags and cover art in all 16 FMT-01 formats (MP3, MP4, M4A,
  M4B, M4V, MKA, MKV, FLAC, OGG, Opus, AIFF, DSF, MPC, WavPack, WAV, WebM) through TagLib
  2.3, keeping unknown frames (FMT-03), with atomic saves.
- **File list and Tag Panel:** an `NSTableView` file list (custom, reorderable columns;
  sorting; filter; drag-drop) and a Tag Panel that edits common and custom fields across
  a selection, with mixed values, inline editing, undo/redo and explicit Save.
- **Cover art:** show, set (picker, drag, paste), remove and export.
- **Transforms:** rename files from tags; number tracks (chapter-aware); Quick Actions
  (import tags from filenames, copy fields, change case, find and replace); Saved Edits
  (action groups, with import and export).
- **Online tags:** MusicBrainz, Discogs, Audible (audiobooks) and user-defined JSON sources.
- **Split by chapters:** when an audiobook's files end partway through chapters, Get Tags
  can make one new file per chapter (MP3, M4A/M4B). It copies the audio without
  re-encoding, cuts in pauses, and never changes the originals.
- **Backups:** every change backs up the original first. Settings ▸ Backups sets how many
  to keep per file, the folder, on/off, and deletes old ones; File ▸ Restore from Backup…
  puts one back after previewing the changes.

Open work is tracked in GitHub issues.

Regenerate test fixtures with `./scripts/make-fixtures.sh` (needs ffmpeg).

## How Liner is built and checked

Liner is written with the help of AI. The author decides what is built, reviews each pull
request, and merges it; Claude Code (Anthropic's coding tool) writes much of the code and
the tests. Commits it worked on say `Co-Authored-By: Claude`, and its instructions are in
[`CLAUDE.md`](CLAUDE.md). Everything below is public, so you can check the work yourself.

- **Automated tests:** more than 600 test cases in `Packages/Core/Tests` (pattern engine,
  editing, tag reading and writing in every format, online sources) and `AppTests` (the
  whole app, from loading files to the bytes saved on disk). Test audio files for all 16
  formats are in `Fixtures/`, made by `scripts/make-fixtures.sh`.
- **CI:** every pull request and every merge to `main` runs the full test suite on a Mac
  runner; the logs are on the [Actions](https://github.com/kingoftheheap/liner/actions)
  tab, failures included. Release disk images are built there, not on a personal machine.
- **Hand checks:** what tests can't see (how the interface looks and responds) is checked
  step by step, by the author or by Claude using the Mac's screen. The steps and their
  PASS/FAIL results are kept in `docs/`, including runs that failed.
- **Traceable requirements:** every feature has an ID in
  [`liner-requirements.md`](liner-requirements.md) (EDIT-02, REN-04, ...), and commits
  name the IDs they implement.
- **Review for bugs and security:** problems found are filed as
  [GitHub issues](https://github.com/kingoftheheap/liner/issues?q=is%3Aissue) and fixed
  with tests, in public pull requests.

To run the tests yourself on an Apple Silicon Mac with macOS 15 and Xcode: install the
prerequisites below, then run `make bootstrap` once and `make test-all`.

## Scope locks

Apple Silicon only (arm64), macOS 15+ minimum, unsigned / ad-hoc signing (no
notarization, no App Sandbox). These are decided — see requirements §2.

## Prerequisites

- macOS 15+ on Apple Silicon, Xcode 15+ (run `xcodebuild -runFirstLaunch` once after install)
- `brew install xcodegen cmake ninja swiftformat`

## Commands

| Command | Does |
|---------|------|
| `make bootstrap` | Build & vendor TagLib into `Vendor/` (run once / on version bump) |
| `make build` | Regenerate the Xcode project and build the app |
| `make test` | Run the package tests: logic (`MetaCore`), tag engine (`TagKit`) and tag sources |
| `make test-app` | Run the app tests (the whole app, end to end) |
| `make test-all` | Run both; `make test-all-clean` first discards Xcode's cached build |
| `make run` | Build and launch the app |
| `make package` | Build a Release app and package `dist/Liner.dmg` |
| `make fmt` | Format all Swift sources |
| `make clean` | Remove generated/derived artifacts |

A single logic test: `make test ARGS=` or
`swift test --package-path Packages/Core --filter <name>`.

## Layout

`Packages/Core` holds the logic (portable `MetaCore`, the `TagKitC`→`TagKit` engine,
`TagSources`, and `AudioSplit`); `App` holds the SwiftUI/AppKit shell; `scripts` drives the build;
`Vendor` and `Liner.xcodeproj` are generated. Full map in build framework §2.

## License

Liner is free software: you can redistribute it and/or modify it under the terms of the
GNU General Public License version 3, as published by the Free Software Foundation. It
is distributed without any warranty. See [LICENSE](LICENSE).

Copyright (C) 2026 kingoftheheap.

Liner includes TagLib (GNU LGPL 2.1) and UTF8-CPP (Boost Software License 1.0); see
[THIRD-PARTY-NOTICES.txt](THIRD-PARTY-NOTICES.txt). Both files are also inside the app
(`Liner.app/Contents/Resources`) and on the disk image. Each release on the
[Releases page](https://github.com/kingoftheheap/liner/releases) also carries the exact
TagLib source built into it, UTF8-CPP included (`taglib-<version>-source.tar.gz`).
