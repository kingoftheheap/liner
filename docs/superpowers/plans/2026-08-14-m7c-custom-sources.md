# M7c — Custom User-Defined Tag Sources Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let a user add a JSON REST tag source without writing code, by describing it declaratively — URL templates, key paths, a closed transform set, and one optional secret — and drive it through the existing `TagSource` protocol so search → match → preview → apply is unchanged.

**Architecture:** `SourceDefinition` (Codable value type) + `ValuePath` (tiny path resolver) + `ValueTransform` (closed enum) + `SourceDefinitionValidator` describe and check a source; `CustomTagSource` conforms to `TagSource` and executes one definition against the existing `HTTPClient`/`RateLimiter`; `SourceDefinitionStore` persists definitions as JSON in Application Support; Settings gains a list, an editor, and a live tester. Secrets reuse M7b's `KeychainCredentialStore`. `ReleaseMatcher` and `LibraryModel.applyReleaseMatch` are reused unchanged.

**Tech Stack:** Swift 6, `URLSession`, `Security` (Keychain), SwiftUI, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-08-14-m7c-custom-sources-design.md`

## Global Constraints

- Apple Silicon only; minimum macOS 15; unsigned / ad-hoc only. No new third-party dependencies.
- Swift 6 `complete` strict concurrency; types `Sendable`; no data races. No force-unwraps in `MetaCore`/`TagSources`. Typed errors.
- Definitions are **data, never code**. No evaluator, no scripting, no filesystem or process access from a definition. The only capability granted is an HTTPS request to a URL the user typed.
- Secrets live only in the Keychain (account `custom.<id>`) and the outgoing auth header/query. `{secret}` in a URL template is a validation error. Never logged, never written into a definition file, never committed.
- Every custom request: `await rateLimiter.waitTurn()`, `User-Agent: Liner/<MetaCore.version> ( https://github.com/kingoftheheap/liner )`, HTTPS-only (including after redirect), 10 MB response cap, 5 MB cover cap with an image-decode check. `429` → `SourceError.rateLimited`; `401` → `SourceError.http(401)`; cover `404` → nil.
- Transforms **fail soft**: a failing transform leaves the value unchanged, never clears it. A path that resolves to nothing yields an absent field, not an empty string — blank values must never reach `applyReleaseMatch` and clear a tag.
- Tests never touch the real network or the real Keychain. `make fmt` before each commit; reference `SRC-03` (and `SRC-06` where auth/rate limits apply) in commit messages.
- Package tests: `swift test --package-path Packages/Core`. App tests: `make test-app`. Build: `make build`.

## File Structure

- `Packages/Core/Sources/MetaCore/TimeLimitedRegex.swift` — deadline + input-cap wrapper; sync and async forms.
- `Packages/Core/Sources/MetaCore/TextTransform.swift` — **modify**: route `Replacer` through `TimeLimitedRegex` (signature unchanged).
- `Packages/Core/Sources/TagSources/ValuePath.swift` — path parser + total resolver over decoded JSON.
- `Packages/Core/Sources/TagSources/ValueTransform.swift` — closed transform enum + applier.
- `Packages/Core/Sources/TagSources/SourceDefinition.swift` — `SourceDefinition`, `RequestSpec`, `FieldMapping`, `AuthSpec`, `CoverSpec`.
- `Packages/Core/Sources/TagSources/SourceDefinitionValidator.swift` — typed validation errors.
- `Packages/Core/Sources/TagSources/CustomTagSource.swift` — `CustomTagSource: TagSource` + request safety limits.
- `Packages/Core/Sources/TagSources/SourceDefinitionStore.swift` — Application Support JSON persistence + starter definitions.
- `Packages/Core/Tests/MetaCoreTests/TimeLimitedRegexTests.swift`
- `Packages/Core/Tests/TagSourcesTests/…` — path, transform, definition, validator, source, store tests + `Fixtures/custom-*.json`.
- `App/Features/FileList/LibraryModel.swift` — **modify**: custom definitions in `availableSources`, secret plumbing.
- `App/Features/Preferences/CustomSourceList.swift`, `CustomSourceEditor.swift`, `CustomSourceTester.swift` — new UI.
- `App/Features/Preferences/SettingsView.swift` — **modify**: host the Custom Sources section.
- `AppTests/LibraryModelIntegrationTests.swift` — **modify**: availability + end-to-end apply.

---

### Task 1: `TimeLimitedRegex` in MetaCore, and route `TextTransform` through it

Closes a hole that already exists in shipped code (QA-03 takes user-supplied patterns). Do this first so every later regex use is covered by construction.

**Files:**
- Create: `Packages/Core/Sources/MetaCore/TimeLimitedRegex.swift`
- Create: `Packages/Core/Tests/MetaCoreTests/TimeLimitedRegexTests.swift`
- Modify: `Packages/Core/Sources/MetaCore/TextTransform.swift`

**Interfaces:**
- Produces:
  - `public struct TimeLimitedRegex: Sendable`
  - `public init?(pattern: String, options: NSRegularExpression.Options = [], deadline: Duration = .milliseconds(250), maxInputLength: Int = 100_000)` — `nil` on an uncompilable pattern (matching `Replacer`'s existing "invalid regex leaves strings unchanged" behavior)
  - `public enum RegexOutcome<T>: Sendable { case completed(T); case timedOut; case inputTooLong }`
  - `public func replace(in string: String, template: String) -> RegexOutcome<String>`
  - `public func firstMatch(in string: String, group: Int) -> RegexOutcome<String?>`
  - `public func replaceAsync(in string: String, template: String) async -> RegexOutcome<String>`

- [ ] **Step 1: Write failing tests.**

```swift
import Foundation
import Testing
@testable import MetaCore

@Test func completesNormalPattern() {
    let regex = TimeLimitedRegex(pattern: #"(\d+)"#)
    #expect(regex?.replace(in: "abc 42", template: "N") == .completed("abc N"))
}

@Test func invalidPatternReturnsNil() {
    #expect(TimeLimitedRegex(pattern: "(unclosed") == nil)
}

@Test func rejectsOversizeInputBeforeMatching() {
    let regex = TimeLimitedRegex(pattern: "a", maxInputLength: 10)
    #expect(regex?.replace(in: String(repeating: "a", count: 11), template: "b") == .inputTooLong)
}

// Many-match case: the deadline is checked between matches, so this is the case the
// timeout genuinely stops. Must return, not hang.
@Test func stopsRunawayManyMatchWork() async {
    let regex = TimeLimitedRegex(pattern: "a", deadline: .milliseconds(20), maxInputLength: 5_000_000)
    let outcome = regex?.replace(in: String(repeating: "a", count: 2_000_000), template: "bbbb")
    #expect(outcome == .timedOut || outcome == .completed(String(repeating: "bbbb", count: 2_000_000)))
    // Either is acceptable — the assertion that matters is that this test terminates.
}

@Test func asyncFormBoundsTheCaller() async {
    let regex = TimeLimitedRegex(pattern: "a", deadline: .milliseconds(20), maxInputLength: 5_000_000)
    let clock = ContinuousClock()
    let elapsed = await clock.measure {
        _ = await regex?.replaceAsync(in: String(repeating: "a", count: 2_000_000), template: "bbbb")
    }
    #expect(elapsed < .seconds(2))   // caller returns promptly regardless of the match
}

@Test func firstMatchExtractsGroup() {
    let regex = TimeLimitedRegex(pattern: #"^(\w+) - "#)
    #expect(regex?.firstMatch(in: "Artist - Album", group: 1) == .completed("Artist"))
}
```

- [ ] **Step 2: Run — expect failure.** `swift test --package-path Packages/Core --filter TimeLimitedRegexTests` → FAIL (type undefined).

- [ ] **Step 3: Implement `TimeLimitedRegex`.**
  - Sync path: check `maxInputLength` first → `.inputTooLong`. Then drive `enumerateMatches(in:options:range:using:)`, accumulating replacements manually, checking `ContinuousClock.now` against the deadline in the block and setting `stop.pointee = true` when it expires → `.timedOut`.
  - Async path: `Task.detached` running the sync call, raced against `Task.sleep(for: deadline)` in a task group; first result wins, the loser is cancelled. Document in a comment that cancelling does not stop an in-flight `NSRegularExpression` match — the detached task may outlive the call, and `maxInputLength` is the containment.
  - **Do not** silently widen `maxInputLength`. A value longer than the cap is a `.inputTooLong` outcome the caller handles, not a truncation.

- [ ] **Step 4: Route `TextTransform.Replacer` through it.** In the `.regex` case, hold a `TimeLimitedRegex` instead of a bare `NSRegularExpression`. `apply(_:)` keeps its exact signature and return type: `.completed(s)` → `s`; `.timedOut` / `.inputTooLong` → return the input unchanged (consistent with the documented "invalid regex leaves the string unchanged" contract).

- [ ] **Step 5: Run the full package suite.** `swift test --package-path Packages/Core` → all green, **including the existing `TextTransform`, Quick Action, and Action Group tests**. This is a CACE change to shipped M5/M6 behavior; a single unexplained failure here means stop and investigate, not adjust the test.

- [ ] **Step 6: `make fmt`, commit.** `SRC-03: time-limit user-supplied regex (also covers QA-03)`

---

### Task 2: `ValuePath` — parser and total resolver

**Files:**
- Create: `Packages/Core/Sources/TagSources/ValuePath.swift`
- Create: `Packages/Core/Tests/TagSourcesTests/ValuePathTests.swift`

**Interfaces:**
- Produces:
  - `public struct ValuePath: Codable, Sendable, Equatable, CustomStringConvertible`
  - `public init(_ text: String) throws` — throws `ValuePathError` on malformed syntax
  - `public func resolve(_ json: Any) -> Any?` — single value
  - `public func resolveArray(_ json: Any) -> [Any]` — for `resultsPath`; empty when absent
  - `public var containsArrayWildcard: Bool` — validator uses this to reject `[]` outside `resultsPath`
  - `public enum ValuePathError: Error, Equatable { case empty, malformed(String) }`

**Syntax:** dot-separated keys; `[]` = the array at this key (legal only in `resultsPath`); `[n]` = fixed index; optional leading `$.` accepted and ignored. Resolution is **total** — missing key, null, or type mismatch yields `nil`, never an error.

- [ ] **Step 1: Write failing tests.** Cover: `"artist.name"` nested; `"images[0].url"` indexed; `"data[]"` wildcard via `resolveArray`; `"$.data[]"` leading-`$` equivalence; missing key → nil; JSON `null` → nil; type mismatch (`"a.b"` where `a` is a string) → nil; index out of range → nil; `resolveArray` on a non-array → `[]`; `""` → throws `.empty`; `"a..b"` and `"a[x]"` → throw `.malformed`; `Codable` round-trip through its string form.

- [ ] **Step 2: Run — expect failure.**

- [ ] **Step 3: Implement.** Parse once into `[Component]` (`.key(String)`, `.index(Int)`, `.wildcard`); resolve by walking `[String: Any]` / `[Any]` from `JSONSerialization`. Encode/decode as the original string.

- [ ] **Step 4: Run — expect pass.** `make fmt`, commit.

---

### Task 3: `ValueTransform` — the closed set

**Files:**
- Create: `Packages/Core/Sources/TagSources/ValueTransform.swift`
- Create: `Packages/Core/Tests/TagSourcesTests/ValueTransformTests.swift`

**Interfaces:**
- Produces:
  - `public enum ValueTransform: Codable, Sendable, Equatable, CaseIterable-ish` with cases: `trim(characters: String?)`, `collapseWhitespace`, `replace(find: String, with: String)`, `regexReplace(pattern: String, with: String)`, `regexExtract(pattern: String, group: Int)`, `split(separator: String, index: Int)`, `join(separator: String)`, `slice(offset: Int, count: Int?)`, `padLeft(width: Int, character: String)`, `integer`, `date(output: String)`, `changeCase(LetterCase)`, `decodeHTMLEntities`, `removeBracketed(kinds: [BracketKind])`, `mapValues(table: [String: String])`, `resolveURL(base: String)`, `percentDecode`
  - `public static func apply(_ transforms: [ValueTransform], to value: TransformValue) -> TransformValue` where `TransformValue` is `.string(String)` or `.list([String])` (so `join` has something to act on after a wildcard resolve)
  - `public var label: String` — for the editor's transform chips

- [ ] **Step 1: Write failing tests — one happy path and one failure-leaves-unchanged path per case.** Specifically:
  - `regexReplace` / `regexExtract` with an **uncompilable** pattern → value unchanged (not empty).
  - `regexReplace` that **times out** (long input, pathological pattern) → value unchanged.
  - `split` with an out-of-range index → unchanged. `slice` past the end → unchanged.
  - `integer` on `"Track 3 of 12"` → `"3"`; on `"none"` → unchanged.
  - `date(output: "yyyy")` on `"2019-04-26T07:00:00Z"` → `"2019"`; on `"2019"` → `"2019"`; on `"not a date"` → unchanged.
  - `decodeHTMLEntities` on `"Rock &amp; Roll"` → `"Rock & Roll"`; on `"&notanentity;"` → unchanged.
  - `removeBracketed([.round])` on `"Album (Remastered 2011)"` → `"Album"`; nested/unbalanced brackets → unchanged.
  - `mapValues` miss → passthrough. `resolveURL` on an already-absolute URL → unchanged. `padLeft` when already wide enough → unchanged.
  - Ordering: `[.split(" - ", 1), .trim(nil), .changeCase(.title)]` composes left to right.

- [ ] **Step 2: Run — expect failure.**

- [ ] **Step 3: Implement.** `changeCase` delegates to `MetaCore.TextTransform.changeCase`. `regexReplace`/`regexExtract` go through `TimeLimitedRegex`, mapping `.timedOut`/`.inputTooLong` to unchanged. `date` tries ISO 8601 then a short list of common layouts with a fixed `en_US_POSIX` locale — never the user's locale, which would make output machine-dependent. `decodeHTMLEntities` is hand-rolled over the named entities that actually appear (`&amp; &lt; &gt; &quot; &#39; &apos;`) plus numeric `&#NN;`/`&#xNN;` — **not** `NSAttributedString`'s HTML importer, which is main-thread-only and would drag WebKit in.

- [ ] **Step 4: Run — expect pass.** `make fmt`, commit.

---

### Task 4: `SourceDefinition` + `SourceDefinitionValidator`

**Files:**
- Create: `Packages/Core/Sources/TagSources/SourceDefinition.swift`
- Create: `Packages/Core/Sources/TagSources/SourceDefinitionValidator.swift`
- Create: `Packages/Core/Tests/TagSourcesTests/SourceDefinitionTests.swift`
- Create: `Packages/Core/Tests/TagSourcesTests/Fixtures/custom-definition.json`

**Interfaces:**
- Produces:
  - `public struct SourceDefinition: Codable, Sendable, Equatable, Identifiable { id, displayName, search, release, cover, auth, minRequestInterval }`
  - `public struct RequestSpec: Codable, Sendable, Equatable { urlTemplate, headers, resultsPath, fields: [String: FieldMapping] }`
  - `public struct FieldMapping: Codable, Sendable, Equatable { path, transforms, fallback }`
  - `public struct AuthSpec: Codable, Sendable, Equatable { placement: .header/.query, name, format, required }`
  - `public enum CoverSpec: Codable, Sendable, Equatable { case path(ValuePath); case template(String) }`
  - `public enum SourceDefinitionError: Error, Equatable, CustomStringConvertible` — one case per rule below
  - `public static func validate(_ definition: SourceDefinition) -> [SourceDefinitionError]`

**Field vocabulary (fixed; unknown keys are an error, not a silent no-op):**
`search`: `id` (required), `title`, `artist`, `date`, `trackCount`.
`release`: `title`, `artist`, `date` from the root; `track.position`, `track.title`, `track.artist`, `track.disc` from each element under `resultsPath`.

**Validation rules:** missing/blank `id` or `displayName`; `id` not a slug (`[a-z0-9-]+`); duplicate `id` against the existing set; `search.fields["id"]` missing; unknown field key; non-HTTPS `urlTemplate`; `{secret}` present in a `urlTemplate`; unknown `{placeholder}`; `search.urlTemplate` missing `{query}`; `release.urlTemplate` missing `{id}`; `[]` wildcard used outside `resultsPath`; `release.resultsPath` missing while `track.*` fields exist; uncompilable regex in any transform; `minRequestInterval` below 0.2 (clamped **and** reported so the editor shows what happened); `auth.format` missing `{secret}`.

- [ ] **Step 1: Write failing tests.** A valid fixture decodes and validates clean; then one test per rule asserting the exact error case. Plus a `Codable` round-trip and a forward-compat check: an unknown *top-level* key in the JSON decodes without throwing (so a newer definition degrades rather than failing to load), while an unknown *field* key is a validation error.

- [ ] **Step 2: Run — expect failure.**

- [ ] **Step 3: Implement.** Validator returns a list, never a bool. Errors carry the offending path/key in their `description` so the editor and the tag-source sheet can show something actionable.

- [ ] **Step 4: Run — expect pass.** `make fmt`, commit.

---

### Task 5: `CustomTagSource` against a mock client

**Files:**
- Create: `Packages/Core/Sources/TagSources/CustomTagSource.swift`
- Create: `Packages/Core/Tests/TagSourcesTests/CustomTagSourceTests.swift`
- Create: `Packages/Core/Tests/TagSourcesTests/Fixtures/custom-search.json`, `custom-release.json`

**Interfaces:**
- Produces:
  - `public struct CustomTagSource: TagSource` with `init(definition: SourceDefinition, client: HTTPClient, secret: @Sendable () -> String?, rateLimiter: RateLimiter? = nil)` — mirroring `DiscogsSource` so the secret is read live per request
  - `id` / `displayName` from the definition

- [ ] **Step 1: Write failing tests.** Against a mock `HTTPClient`:
  - search happy path → `[SourceSearchResult]` with transforms applied; release happy path → `SourceRelease` with tracks from `resultsPath`, sequential positions, disc default 1
  - a field whose path resolves to nothing is **absent**, and `fallback` is used when present — assert no empty string reaches the model
  - secret injected as a header; secret injected as a query parameter; `required` secret missing → `SourceError.http(401)` without a request being sent
  - `User-Agent` present on every request; rate limiter awaited
  - `401` → `.http(401)`; `429` → `.rateLimited`; cover `404` → `nil`; other non-200 → `.http(status)`
  - **safety:** `http://` URL refused without a request; a redirect to `http://` refused; a response over 10 MB refused; a cover over 5 MB refused; cover bytes that don't decode as an image → `nil` rather than being passed on
  - `minRequestInterval: 0.05` is clamped to 0.2

- [ ] **Step 2: Run — expect failure.**

- [ ] **Step 3: Implement.** Build the URL by substituting percent-encoded `{query}`/`{id}`; apply headers, then auth. Decode with `JSONSerialization` (not `Codable` — the shape is unknown at compile time). Resolve `resultsPath`, then each `FieldMapping`, then transforms. Enforce the caps by checking `Content-Length` where present **and** the actual byte count after read.

- [ ] **Step 4: Run — expect pass.** `make fmt`, commit.

---

### Task 6: `SourceDefinitionStore` + starter definitions

**Files:**
- Create: `Packages/Core/Sources/TagSources/SourceDefinitionStore.swift`
- Create: `Packages/Core/Sources/TagSources/StarterDefinitions.swift`
- Create: `Packages/Core/Tests/TagSourcesTests/SourceDefinitionStoreTests.swift`

**Interfaces:**
- Produces:
  - `public struct SourceDefinitionStore: Sendable { init(directory: URL); func load() -> [SourceDefinition]; func save(_:) throws; func delete(id:) throws }` — same shape as `ActionGroupStore`
  - `public enum StarterDefinitions { public static let all: [SourceDefinition] }` — iTunes Search and Deezer, both keyless

- [ ] **Step 1: Write failing tests.** Round-trip save/load in a temp directory; a corrupt JSON file is skipped rather than failing the whole load; file mode is `0600`; `delete` removes it; **both starter definitions pass `validate` with zero errors** (this is the test that keeps them honest); starters are marked read-only and `save` over a starter id throws.

- [ ] **Step 2: Run — expect failure.** **Step 3: Implement.** Mirror `ActionGroupStore`'s Application Support layout. **Step 4: Run — expect pass.** `make fmt`, commit.

---

### Task 7: `LibraryModel` wiring

**Files:**
- Modify: `App/Features/FileList/LibraryModel.swift`
- Modify: `AppTests/LibraryModelIntegrationTests.swift`

- [ ] **Step 1: Write failing app tests.** With an injected temp-directory store and an `InMemoryCredentialStore`: valid custom definitions appear in `availableSources` after the built-ins; an invalid definition is withheld; a definition whose `auth.required` is true but whose secret is unset is withheld with a reason; an end-to-end apply through a fixture-backed `CustomTagSource` reuses the existing `applyReleaseMatch` assertions (one undoable action, blank values never clear tags).

- [ ] **Step 2: Run — expect failure.** `make test-app`.

- [ ] **Step 3: Implement.** Add an injectable `definitionStore` alongside the existing `backupStore`/`credentialStore`. Load definitions on launch; build `CustomTagSource`s with a secret closure over `credentialStore` keyed `custom.<id>`. Expose `customDefinitions`, `saveDefinition`, `deleteDefinition`, and per-definition validation errors for the editor.

- [ ] **Step 4: Run — expect pass.** `make fmt`, commit.

---

### Task 8: Settings UI — list and editor

**Files:**
- Create: `App/Features/Preferences/CustomSourceList.swift`, `App/Features/Preferences/CustomSourceEditor.swift`
- Modify: `App/Features/Preferences/SettingsView.swift`

- [ ] **Step 1: Build the list.** A "Custom Sources" section beside the existing Discogs token field: definitions with a valid/invalid badge, add / duplicate / delete. Starters are listed as read-only with a "Duplicate to edit" affordance. Deleting prompts, and also clears that source's Keychain secret.

- [ ] **Step 2: Build the editor form.** Sections for identity, search request, release request, cover, and auth. Field mappings are rows of path + ordered transform chips (add / reorder / remove / edit). The secret is its own `SecureField` writing to the Keychain — it is never part of the definition being edited, and the form shows only whether one is set.

- [ ] **Step 3: Surface validation live.** Show `SourceDefinitionValidator` errors inline against the offending field as the user types. An invalid definition still saves (so work isn't lost) but stays out of the Tag Sources picker, with the reason shown in the list.

- [ ] **Step 4: `make build`, launch, exercise by hand.** Create, edit, duplicate, delete; confirm an invalid definition is withheld from the picker and a valid one appears.

- [ ] **Step 5: `make fmt`, commit.**

---

### Task 9: The live tester

Without this the editor is unusable — a wrong path and a wrong URL look identical.

**Files:**
- Create: `App/Features/Preferences/CustomSourceTester.swift`

- [ ] **Step 1: Build the test panel.** A sample query field and a Run button inside the editor. Runs one real `search` through the definition being edited (never the saved copy) and shows the parsed candidates.

- [ ] **Step 2: Show the per-field trace.** For each mapped field: the path, the raw resolved value, the value after each transform, and the final result — plus an explicit "path resolved to nothing" marker. This is the diagnostic that makes a broken definition fixable.

- [ ] **Step 3: Surface errors as themselves.** HTTP status, timeout, non-HTTPS refusal, size-cap refusal, and validation errors each show as what they are. Never collapse them into "test failed". Redact the secret from anything displayed.

- [ ] **Step 4: `make build`, launch, test against a live keyless API.** `make fmt`, commit.

---

### Task 10: Verification gate and documentation

- [ ] **Step 1: `make test-all` green** — package and app suites, including the M5/M6 tests touched by Task 1.
- [ ] **Step 2: `make build`** produces a launchable `.app`.
- [ ] **Step 3: Live smoke test.** Build a custom source **from scratch in the editor** (not from a starter) against a real keyless JSON API, then run search → pick → preview → apply per-track over a folder of real files. Confirm on disk: correct per-track tags, cover embedded, one undo reverts the batch, and a backup exists under Application Support.
- [ ] **Step 4: Confirm no secret leakage.** Grep the definition files, logs, and any debug output for the token used in the smoke test.
- [ ] **Step 5: Update `CLAUDE.md`** — M7c complete, what custom sources are and are not (JSON REST only; `.src` explicitly rejected, with a pointer to the spec's non-goals), and the note that `TimeLimitedRegex` now backs QA-03. Update the roadmap line to make M8 the next task.
- [ ] **Step 6: `make fmt`, open the PR.** Reference `SRC-03` and `SRC-06`.

## Self-Review

- Engine tasks (1–6) are all fixture-testable and land before any UI exists, so the semantics are settled before the form is built over them.
- Task 1 changes shipped M5/M6 behavior. Its gate is the **whole** package suite, not just the new tests.
- The riskiest assumption is that paths plus seventeen transforms cover the real APIs. Task 9's tester is what turns that from a guess into a fast feedback loop; the starter definitions in Task 6 are the first evidence, which is why validating them is a test and not a manual check.
- Fail-soft is asserted everywhere a value could go missing, because the M5 P0 bugs were exactly this: transforms that cleared tags instead of leaving them alone.
