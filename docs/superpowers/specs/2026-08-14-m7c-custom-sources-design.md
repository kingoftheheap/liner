# M7c — Custom user-defined tag sources (JSON REST)

**Status:** draft design, pre-implementation
**Date:** 2026-08-14
**Requirements:** SRC-03 (custom/extensible tag sources), plus the auth and rate-limit halves of SRC-06 as they apply to user-defined sources. Builds on M7a/M7b.

## Goal

Let a user add a new online tag source without writing code, by describing a JSON REST API declaratively: URL templates for search and release lookup, key paths that pull values out of the responses, a small closed set of value transforms, and an optional single secret. A `CustomTagSource` drives any such definition through the existing `TagSource` protocol, so search → match → preview → apply is unchanged from M7a.

Definitions are data, not scripts. There is no evaluator, no embedded language, and no way for a definition to touch the filesystem or run code — the only capability it grants is an HTTPS request to a URL the user typed.

## Non-goals (M7c)

- **Mp3tag `.src` Web Sources Framework compatibility.** Evaluated and rejected on 2026-08-14. Its parser language is ~45 cursor commands over raw response text (`FindLine`/`SayUntil`/`Do…While`/`RegexpReplace`, output buffers, `%output%` interpolation, includes, `.settings` variables, multiple encodings) — an interpreter comparable in size to M7a and M7b combined, followed by an open-ended tail of quirk-matching against community scripts that scrape live sites and break when those sites change. There is no cheap subset: JSON-mode scripts use the same command set as HTML ones. A new native source costs about a day using the pattern M7a/M7b established, so the framework only pays off past roughly five to ten unforeseeable sources.
- HTML scraping and XML responses. JSON only.
- OAuth of any flavor. One secret per source, or none.
- Sharing, importing, or exporting definitions between users. Definitions are local JSON; a file-based exchange is cheap to add later.
- Per-source cover-art *search* (a separate cover query endpoint). Cover comes from the release response or a template built from the release ID.

## Architecture

New pieces live in `TagSources` (engine) and `App` (UI). Dependency direction is unchanged.

```
TagSources (→ MetaCore)
├── SourceDefinition           Codable value type: the whole user-defined source
│   ├── RequestSpec                url template + headers + results path + field map
│   ├── FieldMapping               value path + ordered transforms + fallback
│   ├── ValueTransform             closed enum (see below)
│   └── AuthSpec                   header/query placement, name, format
├── ValuePath                  minimal path parser + resolver over decoded JSON
├── CustomTagSource            conforms to TagSource; drives one SourceDefinition
├── SourceDefinitionStore      loads/saves definitions as JSON in Application Support
└── SourceDefinitionValidator  structural + safety checks, returns editor-facing errors

App
├── Features/Preferences/CustomSourceList     list, add, duplicate, delete
├── Features/Preferences/CustomSourceEditor   form over SourceDefinition + secret field
└── Features/Preferences/CustomSourceTester   live test query → parsed results + per-path trace
    (LibraryModel.availableSources gains the valid custom definitions)
```

### Components

**`SourceDefinition`** — `Codable`, `Sendable`, identified by a stable slug:

```
id: String                  // "deezer" — also the Keychain account suffix
displayName: String
search: RequestSpec         // resultsPath → array of candidates
release: RequestSpec        // resultsPath → array of tracks
cover: CoverSpec?           // .path(ValuePath) from the release body, or .template(String)
auth: AuthSpec?
minRequestInterval: Double  // seconds; default 1.0, clamped to >= 0.2
```

**`RequestSpec`** — `urlTemplate`, static `headers`, optional `resultsPath`, and `fields: [String: FieldMapping]` keyed by a fixed vocabulary. Search fields: `id` (required), `title`, `artist`, `date`, `trackCount`. Release fields: `title`, `artist`, `date` read from the response root, and `track.position`, `track.title`, `track.artist`, `track.disc` read from each element under `resultsPath`. Unknown keys are a validation error, not a silent no-op.

URL templates take `{query}` (percent-encoded) and `{id}`. `{secret}` is **rejected** in a URL template — secrets go through `AuthSpec` so they never land in a definition file or a log.

**`FieldMapping`** — a `ValuePath`, an ordered `[ValueTransform]`, and an optional literal `fallback` used when the path resolves to nothing.

**`ValuePath`** — deliberately tiny, not JSONPath. Dot-separated keys, `[]` for "the array at this key" (legal only in `resultsPath`), `[n]` for a fixed index. An optional leading `$.` is accepted and ignored. `data[]`, `artist.name`, `images[0].url`. Resolution is total: a missing key, a null, or a type mismatch yields no value rather than an error, and the field falls back or stays absent.

**`ValueTransform`** — a closed enum. Every case is data, testable in isolation, and reuses an existing primitive where one exists. Transforms apply in order; any failure leaves the value unchanged rather than clearing it, so a bad pattern degrades to "untransformed" instead of "empty tag".

| Case | Purpose |
| --- | --- |
| `trim(characters:)` | Whitespace by default, or a named character set |
| `collapseWhitespace` | Runs of whitespace and newlines → a single space |
| `replace(find:with:)` | Literal replace — the common case, no regex engine involved |
| `regexReplace(pattern:with:)` | Pattern replace (time-limited, see below) |
| `regexExtract(pattern:group:)` | Pull one capture group out |
| `split(separator:index:)` | `"Artist - Album"` → either half |
| `join(separator:)` | Collapse a resolved array into one string |
| `slice(offset:count:)` | Fixed substring |
| `padLeft(width:character:)` | `"3"` → `"03"` for track numbers |
| `integer` | Leading integer parse |
| `date(output:)` | Parse ISO 8601 and common layouts, emit a chosen format — subsumes the earlier `year` case as `date(output: "yyyy")` |
| `changeCase(TextTransform.Case)` | Reuses `MetaCore.TextTransform` (QA-02) |
| `decodeHTMLEntities` | `&amp;`, `&#39;` — extremely common in JSON music APIs |
| `removeBracketed(kinds:)` | Strip `(Remastered 2011)`, Discogs' `(2)` artist suffixes, `[Explicit]` |
| `mapValues(table:)` | Exact-match lookup with passthrough default, e.g. genre normalization |
| `resolveURL(base:)` | Relative path → absolute URL, for field values only — the cover URL invariant requires scheme/host/port to match before and after every cover transform, and a relative input has no scheme, so this can never succeed on a cover path |
| `percentDecode` | Occasional in URL-derived values |

The set is deliberately finite and closed. Extending it later means adding a case and two tests, not changing the model.

**Regex time limit.** `NSRegularExpression` has no timeout and Swift's `Regex` also backtracks, so a hostile or merely careless pattern can hang. `MetaCore.TimeLimitedRegex` provides a synchronous entry point (`replace`, `firstMatch`): a hard input-length cap checked before the engine is entered, then matching driven through `enumerateMatches` with a deadline checked in the block, setting `stop` when it expires. This is a drop-in for the existing `TextTransform.Replacer.apply`, which is synchronous and called from `QuickActionPlan` and `ActionGroupRunner` — making it async would ripple through all of M5/M6 for no benefit. The shipped `CustomTagSource` transform pipeline is synchronous top to bottom too, so it uses this same entry point rather than needing an async variant.

What each actually buys, stated plainly. The deadline reliably stops the *many-match* case — a pattern that matches thousands of times across a large body — because `enumerateMatches` checks between matches. It cannot preempt a *single* catastrophically backtracking match; nothing in-process can, short of a separate process, which is not worth it here. The input-length cap is the real containment for that case: the shipped implementation is synchronous throughout, so a single catastrophic match blocks the caller until it finishes on its own, and it's the cap — not the deadline — that keeps such a match from getting started against input large enough to make catastrophic backtracking practical. On expiry of the many-match case's deadline the transform reports a timeout and, per the fail-soft rule, leaves the value unchanged.

The same exposure already exists in shipped code: `TextTransform`'s regex find-replace (QA-03) takes user-supplied patterns through Quick Actions and action groups. `TimeLimitedRegex` therefore goes in `MetaCore`, not `TagSources`, and `Replacer` is routed through the synchronous form in the same change — its public signature is unchanged, so no call site moves. It still touches M5/M6 behavior, so the QA and action-group tests are re-run as part of the gate.

**`CustomTagSource`** — conforms to `TagSource` (`id` and `displayName` from the definition). Constructed with `(definition:, client: HTTPClient, secret: @Sendable () -> String?, rateLimiter:)`, matching `DiscogsSource`'s shape so the secret is read live per request. Per request: `await rateLimiter.waitTurn()`, the standard `User-Agent: Liner/<MetaCore.version> (…)`, definition headers, then the auth injection. Status handling reuses `SourceError` — 401 → `http(401)`, 429 → `rateLimited`, 404 on cover → nil.

**Safety limits enforced at request time**, not just validation: HTTPS scheme only (including after redirects), a 10 MB response cap, a 5 MB cover cap with a decode check before the bytes reach `setCover`, and the clamped rate limiter. These are what keep "a URL the user typed" from becoming a liability.

**`SourceDefinitionStore`** — same shape as `ActionGroupStore`: JSON under Application Support, loaded at launch, `0600`. Two read-only starter definitions ship with the app (iTunes Search and Deezer — both keyless JSON APIs) so the editor is never faced blank; they can be duplicated and edited but not overwritten.

### UI

The Settings scene gains a **Custom Sources** section beside the existing Discogs token field: a list with add / duplicate / delete, and an editor form for the selected definition covering identity, the two requests, field mappings (path plus transform chips), cover, and auth. The secret has its own field writing to `KeychainCredentialStore` under account `custom.<id>` — the same store M7b introduced, so nothing new is needed for storage.

The **Test** control is the load-bearing part. It runs one live search with a sample query and shows the parsed candidates alongside a per-field trace — which path resolved, to what raw value, and what the transforms produced. Without it, a wrong path is indistinguishable from a wrong URL, and the editor is unusable.

Valid definitions appear in the Tag Sources sheet's existing source picker. Invalid ones stay listed in Settings with their validation errors and are withheld from the picker.

## Data flow

Unchanged from M7a once a source is chosen: `source.search → source.release → ReleaseMatcher.plan → LibraryModel.applyReleaseMatch`. `CustomTagSource` is just another `any TagSource`; the matcher, the preview sheet, the blank-value guard, and the undo behavior are all reused as-is.

## Error handling

- Reuse `SourceError`. Definition problems surface as `SourceError.decoding` with a message naming the field and path that failed, so the sheet and the editor's test view can both show something actionable.
- `SourceDefinitionValidator` returns a list of typed errors (missing required `id` mapping, unknown field key, non-HTTPS URL, `{secret}` in a URL, `[]` outside `resultsPath`, uncompilable regex, duplicate source id) rather than a bool.
- A definition that fails validation is never constructed into a `CustomTagSource`.

## Testing

- **Fixtures** (`Packages/Core/Tests/TagSourcesTests/Fixtures/`): a fake search and release response pair plus the definition JSON that reads them; reuse `pixel.png` for cover.
- **Unit (MetaCoreTests):** `TimeLimitedRegex` — a normal pattern completes and returns its match; a known catastrophic pattern against a padded input returns a timeout inside the deadline rather than hanging the test; the input-length cap rejects before entering the engine. Plus the existing `TextTransform` regex tests, re-run unchanged to confirm routing through the helper altered no behavior.
- **Unit (TagSourcesTests, no network):** path parsing and resolution (nested, indexed, missing, null, type mismatch); every transform case, each with a happy path and a failure-leaves-unchanged path; definition decode round-trip; every validator error case; `CustomTagSource` against a mock `HTTPClient` — search/release/cover happy paths, secret injected into a header and into a query parameter, missing secret when `required`, 401/429 mapping, non-HTTPS refusal, oversize response refusal, rate-limit clamp.
- **App integration (LinerTests):** `LibraryModel` exposes valid custom definitions among available sources and withholds invalid ones; an end-to-end apply through a fixture-backed definition reusing the existing `applyReleaseMatch` assertions.
- CI stays offline. A manual live smoke test against one real keyless API, with the definition built entirely in the editor, runs before merge — mirroring M7a/M7b.

## Verification gate

`make test` and `make test-app` green, `make build` launches, and a custom source defined from scratch in the editor completes search → pick → preview → apply per-track against a live API. That satisfies SRC-03 and closes M7.

## Risks

- **The editor is most of the milestone.** The engine half (definition, paths, transforms, `CustomTagSource`, validator) is well-understood and fixture-testable; a form over nested config with a live tester is the larger and less verifiable half. Build the engine first so a definition can be exercised from JSON and tests before any UI exists.
- **Expressiveness will still fall short for some APIs.** The seventeen transforms cover the shapes real JSON music APIs actually return, but paths plus a closed set cannot reshape arbitrary JSON — anything needing conditionals or cross-field arithmetic is out. This is the accepted cost of having no evaluator. Adding a case is cheap; adding an evaluator is the thing this design exists to avoid.
- **The regex time limit bounds the caller, not the work.** See above — an abandoned match keeps running. The input-length cap is the real containment; the deadline protects responsiveness. Routing the existing QA-03 find-replace through the same helper is a behavior change to shipped code (CACE), so its tests are part of this gate.
- **Starter definitions target third-party APIs** whose response shapes can change. They are examples, not supported integrations, and should say so in the UI.
