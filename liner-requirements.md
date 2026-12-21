# Liner — Requirements (Native Swift macOS Tag Editor)

A requirements specification for **Liner**, a native macOS application that replicates the functionality of **Mp3tag for Mac** (the universal tag editor). Derived from the feature set published at https://mp3tag.app/features/.

Each requirement carries an ID (e.g. `FMT-01`) for traceability. Priority is marked **[Must]**, **[Should]**, or **[Could]**.

---

## 1. Guiding Principle

> Make simple tasks easy and complex tasks possible.

The app must present a **single, unified interface** across all supported file types so that mixed-type music libraries can be edited through common workflows, regardless of the underlying tag format.

---

## 2. Platform & Compatibility

| ID | Requirement | Priority |
|----|-------------|----------|
| PLT-01 | Native macOS app written in Swift. | Must |
| PLT-02 | **Apple Silicon only (arm64).** Decided. No Intel/x86_64 support, no universal binary. Simplifies builds, testing, and the TagLib link to a single slice. | Must |
| PLT-03 | **Minimum OS: macOS 15 Sequoia.** Decided. No back-deployment below 15. Unlocks Swift 6 strict concurrency and modern SwiftUI as baseline. | Must |
| PLT-04 | **Distribution channel: direct (outside the Mac App Store), unsigned.** Decided. No Apple Developer Program membership required (the $99/yr fee is avoided). Trade-off: Gatekeeper friction on install (see PLT-05). | Must |
| PLT-05 | **Code signing: ad-hoc only, no notarization.** Decided (fee-free path). The build is **ad-hoc signed** (`codesign --sign -`, applied automatically by Xcode as "Sign to Run Locally") — this is mandatory for arm64 execution on Apple Silicon but requires no certificate or membership. The app is **not** Developer-ID-signed and **not** notarized, so Gatekeeper blocks it by default; users must explicitly allow it on first launch (see DIST-01). Notarization can be added later (re-introduce the $99/yr membership) without rearchitecting. | Must |

### 2.1 Distribution & Install Experience (unsigned path)

| ID | Requirement | Priority |
|----|-------------|----------|
| DIST-01 | Provide clear **first-launch instructions** for getting past Gatekeeper, since the app is unsigned/unnotarized. Steps differ by macOS version: pre-Sequoia users can Control-click → Open; **macOS Sequoia (15) and later removed that shortcut**, so users must open the app once (it's blocked), then go to **System Settings → Privacy & Security → "Open Anyway"**. Document both. | Must |
| DIST-02 | Be aware of the **quarantine attribute** (`com.apple.quarantine`) applied to anything downloaded via a browser — this is what triggers the Gatekeeper prompt. Optionally document the `xattr -dr com.apple.quarantine <app>` escape hatch for advanced users, but do not rely on end users running Terminal. | Should |
| DIST-03 | Package as a `.dmg` (preferred, with a drag-to-Applications layout) or `.zip`. The quarantine flag and bypass behavior apply either way. | Should |
| DIST-04 | Set expectations in release notes/landing page that the app is unsigned and why (no paid membership), to build trust with a security-conscious audience. | Could |

---

## 3. Supported File Formats

| ID | Requirement | Priority |
|----|-------------|----------|
| FMT-01 | Read and write metadata for the following containers/codecs: **MP3, MP4, M4A, M4B, M4V, MKA, MKV, FLAC, OGG, OPUS, AIF, DSF, MPC, WV, WAV, WebM**. | Must |
| FMT-02 | Provide a unified metadata model that abstracts away per-format tag differences (the user edits "Artist", not "TPE1" vs. "©ART"). | Must |
| FMT-03 | Preserve unknown/unsupported tag frames on write (round-trip safety — never silently drop data the app doesn't surface). | Must |
| FMT-04 | Handle files gracefully when no tag is present (create the appropriate default tag type on first save). | Must |

---

## 4. Tag Format Support

| ID | Requirement | Priority |
|----|-------------|----------|
| TAG-01 | Read/write **ID3v1**. | Must |
| TAG-02 | Read/write **ID3v2.3** and **ID3v2.4**. | Must |
| TAG-03 | Read/write **iTunes MP4** atoms. | Must |
| TAG-04 | Read/write **Vorbis Comments** (FLAC, OGG, OPUS). | Must |
| TAG-05 | Read/write **APE** tags. | Must |
| TAG-06 | Let the user choose the target ID3v2 version (2.3 vs 2.4) and whether to keep/strip ID3v1. | Should |
| TAG-07 | Support multi-value fields and correct text encodings (UTF-8/UTF-16) per format. | Must |

---

## 5. Library & File List

| ID | Requirement | Priority |
|----|-------------|----------|
| LIB-01 | Open a folder (recursively, optionally) and load all supported audio files into a file list. | Must |
| LIB-02 | Add files/folders via drag-and-drop from Finder. | Must |
| LIB-03 | Display files in a sortable, multi-column table (the "File List"). | Must |
| LIB-04 | Support multi-select for batch operations across the entire list. | Must |
| LIB-05 | Show unsaved-change indicators per file; require explicit save (or offer auto-save preference). | Must |
| LIB-06 | Refresh/reload to detect on-disk changes. | Should |

---

## 6. Tag Viewing & Editing

| ID | Requirement | Priority |
|----|-------------|----------|
| EDIT-01 | **Bulk editing**: apply a value to a field across many selected files at once. | Must |
| EDIT-02 | Indicate "mixed values" when a field differs across the selection, and allow overwriting all or preserving per-file values. | Must |
| EDIT-03 | **Inline file-list editing**: edit metadata directly in the file-list cells. | Must |
| EDIT-04 | Provide a dedicated **Tag Panel** (sidebar/inspector) for editing standard fields of the selected file(s). | Must |
| EDIT-05 | Support common fields: Title, Artist, Album, Album Artist, Year/Date, Track, Disc, Genre, Comment, Composer, etc. | Must |
| EDIT-06 | Clear/remove individual fields and remove entire tags from files. | Must |

---

## 7. Cover Art

| ID | Requirement | Priority |
|----|-------------|----------|
| ART-01 | Display embedded cover art for the selected file(s). | Must |
| ART-02 | Add/replace cover art (drag-drop image, paste, or file picker). | Must |
| ART-03 | Remove cover art; support multiple images per file where the format allows (e.g. front/back). | Should |
| ART-04 | Download album art from online sources and embed it. | Should |
| ART-05 | Extract/export embedded art to disk. | Could |

**Scope decision (2026-12-13, #11):** Liner handles one picture per file, the front cover. The multiple-images part of ART-03 (front/back) is not planned: most players show only the front cover. Known effect: setting or removing a cover replaces every picture in the file, so a back cover or booklet page in the file is removed. The backup taken before the save still holds it. A save that doesn't touch the cover keeps the other pictures (checked for MP3).

---

## 8. File Renaming (Tag → Filename)

| ID | Requirement | Priority |
|----|-------------|----------|
| REN-01 | Rename files using a user-defined pattern built from metadata placeholders (e.g. `%artist% - %title%`). | Must |
| REN-02 | Support folder creation within the pattern (e.g. `%albumartist%/%album%/...`). | Should |
| REN-03 | Live preview of resulting filenames before applying. | Must |
| REN-04 | Sanitize illegal filesystem characters and handle name collisions. | Must |
| REN-05 | Save/recall reusable rename patterns. | Should |

---

## 9. Import Metadata from Filenames (Filename → Tag)

| ID | Requirement | Priority |
|----|-------------|----------|
| IMP-01 | Parse a filename/path against a user pattern and populate tag fields (inverse of §8). | Must |
| IMP-02 | Live preview of which field gets which parsed value. | Must |
| IMP-03 | Include path segments (parent folders) as parseable tokens. | Should |

---

## 10. Online Tag Sources

| ID | Requirement | Priority |
|----|-------------|----------|
| SRC-01 | Look up and import metadata + cover art from **Discogs**. | Must |
| SRC-02 | Look up and import metadata + cover art from **MusicBrainz**. | Must |
| SRC-03 | Support **custom/extensible Tag Sources** (user-defined source definitions/scripts). | Should |
| SRC-04 | Present search results, let the user pick a release, and map source fields to local fields before applying. | Must |
| SRC-05 | Match a multi-track album release to the selected files (by track order / fuzzy match) and apply per-track. | Must |
| SRC-06 | Respect API authentication, rate limits, and terms of each source. | Must |

### 10a. Split by chapters (added 2026-12-18, #61)

For an audiobook whose files end partway through chapters. Design: `docs/superpowers/specs/2026-12-18-split-by-chapters-design.md`.

| ID | Requirement | Priority |
|----|-------------|----------|
| SPL-01 | Cut an audiobook's files into one new file per listed chapter by copying the compressed audio unchanged (no re-encoding). MP3 and AAC-LC (M4A/M4B). | Should |
| SPL-02 | Take the cut points from the source's chapter list. Refuse when the files' total length differs from the list's by more than 5 seconds. | Must |
| SPL-03 | Move each cut to a pause near its listed time, and mark cuts that have no clear pause. | Must |
| SPL-04 | Preview the file order, the new files, and their start times before anything is written. Give the reason when a split isn't possible. When neither Track tags nor numbered file names give the order, warn and ask for it to be confirmed. Then, for 2 to 8 long parts, suggest the order in which the chapter cuts move most evenly, with the evidence, and say to listen to the new files after splitting (#68). | Must |
| SPL-05 | Never change the originals. Write to a new folder that appears only when complete; a failure, cancel or quit leaves nothing behind. | Must |
| SPL-06 | Give the new files chapter titles, track numbers, book details and a cover. | Must |

---

## 11. Copy Tags from Tags (Tag → Tag)

| ID | Requirement | Priority |
|----|-------------|----------|
| CPY-01 | Copy/move the value of one field into another (e.g. Comment → Title) across selected files. | Must |
| CPY-02 | Support formatting expressions during the copy, not just literal moves. | Should |

---

## 12. Track & Disc Numbering

| ID | Requirement | Priority |
|----|-------------|----------|
| NUM-01 | Auto-numbering wizard to assign sequential **track numbers** in bulk, in the current sort order. | Must |
| NUM-02 | Assign/maintain **disc numbers**. | Must |
| NUM-03 | Options for start value, zero-padding, and `track/total` format (e.g. `3/12`). | Should |

---

## 13. Quick Actions

| ID | Requirement | Priority |
|----|-------------|----------|
| QA-01 | One-off transformations applied to fields and/or filenames. | Must |
| QA-02 | **Case conversion** (UPPER, lower, Title Case, Sentence case). | Must |
| QA-03 | **Find & replace** text (literal and, ideally, regex). | Must |
| QA-04 | Apply to a single field, multiple fields, or filenames; respect current selection. | Must |

---

## 14. Action Groups

| ID | Requirement | Priority |
|----|-------------|----------|
| AG-01 | Combine multiple actions into a single named, reusable workflow. | Must |
| AG-02 | Action library covering at least: format/replace value, case conversion, replace with regex, remove field, import cover, merge/split fields, guess values from a mask. | Must |
| AG-03 | Run an action group against the current selection in one click. | Must |
| AG-04 | Create, edit, reorder, duplicate, and delete action groups; persist them between launches. | Must |
| AG-05 | Import/export action groups for sharing. | Could |

---

## 15. Customization

| ID | Requirement | Priority |
|----|-------------|----------|
| CST-01 | **Custom columns** in the File List — user adds/removes/reorders columns bound to any field. | Must |
| CST-02 | **Custom fields** in the Tag Panel — user configures which fields are shown/edited. | Must |
| CST-03 | Persist column and panel layouts across sessions. | Must |
| CST-04 | Allow editing of arbitrary/non-standard tag fields (free-form field name + value). | Should |

---

## 16. Non-Functional Requirements

| ID | Requirement | Priority |
|----|-------------|----------|
| NFR-01 | **Performance**: load and edit libraries of thousands of files responsively; perform tag reads off the main thread; batch writes efficiently. | Must |
| NFR-02 | **Data safety**: atomic writes (write-to-temp + rename) so a crash never corrupts a file; never lose unknown tag data (see FMT-03). | Must |
| NFR-03 | **Undo/redo** for editing operations, including batch operations. | Should |
| NFR-04 | **Localization** infrastructure (Mp3tag ships multilingual); at minimum, externalize all strings. | Should |
| NFR-05 | **Accessibility**: VoiceOver labels, keyboard navigation, Dynamic Type where applicable. | Should |
| NFR-06 | **Sandbox & entitlements**: App Sandbox is *not* required (direct, unsigned distribution), which simplifies filesystem access — no security-scoped bookmarks for folder access, no sandbox network entitlement for Tag Sources. Hardened Runtime is also not needed (it's only required for notarization, which is descoped). | Should |
| NFR-09 | **Build & release pipeline**: produce an **ad-hoc signed** `.app` (`codesign --sign -`; Xcode's "Sign to Run Locally" does this) so it runs on Apple Silicon, packaged in a `.dmg` or `.zip`. No `notarytool`/`stapler` steps. Automate in CI. | Should |
| NFR-07 | **Privacy**: network access only for explicit Tag Source lookups; no telemetry without consent. | Must |
| NFR-08 | Standard macOS conventions: native menus, Preferences/Settings window, drag-and-drop, multi-window or tabbed support. | Should |

**Scope decision (2026-12-13, #14):** Liner has one library window; multiple library windows and window tabs are not planned (no strong use case). Opening a folder replaces the list (asking first about unsaved edits), and dropping folders adds them to it, so several albums can be edited in one session: select one album's files before Get Tags or Number Tracks, which act on the selection. The rest of NFR-08 (native menus, Settings window, drag-and-drop) is met.

---

## 17. Suggested Technical Architecture (Swift-specific notes)

These are implementation recommendations, not user-facing requirements — but they materially affect scope.

- **Tag engine is the critical decision.** `AVFoundation` (`AVAsset`/`AVMetadataItem`) reads metadata broadly but does **not** provide robust cross-format *writing* (no FLAC/OGG/APE/ID3 write support). The realistic path is to wrap **[TagLib](https://taglib.org/)** (C++) via a Swift/Objective-C++ bridging layer, or adopt a maintained Swift port. TagLib natively covers ID3v1/v2, MP4, Vorbis Comments, and APE — matching requirements §4 almost exactly.
- **UI framework**: The app is table-centric with inline editing, custom columns, and large data sets. **AppKit** (`NSTableView`/`NSOutlineView`) is the more mature choice for this; **SwiftUI** is viable but historically weaker for high-density editable tables — evaluate `Table` performance early, or use a hybrid (SwiftUI shell + AppKit-hosted table).
- **Concurrency**: use Swift Concurrency (`async/await`, actors) to keep tag I/O and network calls off the main thread (NFR-01).
- **Networking**: `URLSession` clients for Discogs and MusicBrainz REST APIs; design a pluggable `TagSource` protocol to satisfy SRC-03.
- **Pattern engine**: build a shared placeholder/expression parser used by renaming (§8), filename import (§9), Tag→Tag copy (§11), and Action Groups (§14) so behavior is consistent everywhere.
- **Persistence**: store action groups, custom columns, tag-panel layouts, and saved patterns as user-editable config (e.g. JSON in Application Support).

---

## 18. Out of Scope (explicitly)

To keep "complex tasks possible" without scope creep, the following are **not** required unless added later: audio playback/transcoding, audio format conversion, editing audio other than the copy-only split in §10a, lyrics fetching, library streaming, and ID3 chapter editing for podcasts (M4B/MKV chapter support may be considered separately).

---

## 19. Traceability Summary

| Source feature (mp3tag.app) | Requirement section |
|------------------------------|---------------------|
| macOS / Apple Silicon | §2 |
| Supported file types | §3 |
| Bulk-editing of tags | §4, §6 |
| File-list editing | §5, §6 |
| Editing of cover-art | §7 |
| Renaming files (Tag → Filename) | §8 |
| Importing metadata from filenames | §9 |
| Online Tag Sources (Discogs, MusicBrainz, custom) | §10 |
| Split by chapters (not in Mp3tag) | §10a |
| Copying tags from tags (Tag → Tag) | §11 |
| Assign track/disc numbers | §12 |
| Quick Actions | §13 |
| Action Groups | §14 |
| Custom columns / Custom fields | §15 |
