# AudiobookDB as a replacement for Audnexus (issue #43)

Checked on 2026-12-07.

## Recommendation

**(c) Keep Audnexus. Do not add AudiobookDB yet.**

On the technical side, AudiobookDB fits well. It needs no key for reads. It looks books up by Audible ASIN. It returns the same per-chapter lengths as Audnexus.

The terms are the blocker. Liner is an app that other people download and run. AudiobookDB's API guide says such an app needs a separate written integration agreement *before* it uses the API, even when the app is free. Liner has no such agreement. Shipping an adapter now would break those terms.

Re-check when either of these happens:

1. **AudiobookDB gives Liner a written integration agreement.** The maintainer applies through the contact page (see "How to apply" below). Then build the fallback described in "Shape of the adapter".
2. **Audnexus's public instance starts to fail, or a shutdown date is announced.** Signs: Get Tags for audiobooks returns repeated HTTP errors or 429s, or the Audnexus README or repo announces an end date. If this happens before an agreement exists, the choices are: self-host Audnexus, or ship book-level-only tagging from Audible search data.

## Findings

### 1. Is there a public API? Key, sign-up, terms, rate limits?

Yes. Base URL `https://api.audiobookdb.org/api`, with an OpenAPI 2.0.0 spec at <https://audiobookdb.org/openapi-public.json>. Docs: <https://audiobookdb.org/docs>.

- **No key for reads.** "The AudiobookDB API is open and free for personal use; anonymous access needs no account." Anonymous GET needs no key. Anonymous *search* is a POST and needs a CSRF cookie first. Liner would not need it, since search stays on Audible.
- **Anonymous limits:** 5 requests/s, burst 30, 15 concurrent, 10,500 cost units per day per IP. A detail request costs 1 unit. So a Liner lookup (2 detail requests) costs 2 units, which allows about 5,000 lookups a day per IP. The live response headers matched this (`ratelimit-limit: 35`, `x-ratelimit-budget: 10499`).
- **Terms (the blocker).** From the API guide, "Eligibility and Written Agreements":
  > An application or service made available to other people—including a free public or multi-user app—requires a separate written integration agreement before that use begins.

  > An account, API key, rate-limit tier, or successful API response does not by itself authorize product integration [...]

  Terms of Service §6.1 (effective 2026-05-25) limits the free license to "personal, non-commercial use", and excludes use "in connection with any product, service, or business without a separate written agreement". §6.2 says "Programmatic access [...] require[s] a separate licensing agreement."
- **Other conditions if an agreement is reached:**
  - "Any app that uses the API must credit AudiobookDB and link to audiobookdb.org."
  - "do not embed a shared key in distributed clients."
  - "Cover art is excluded from the API license." That is the same position as Audnexus's Amazon image URLs. It is not a new risk, but the guide states it outright.
  - Storage terms say the personal-use license gives no "permanent library retention". Writing tags into a user's own files likely counts as "user-selected library records", but an agreement should confirm that.
- There is an "Ecosystem Partner" tier, "Free on approval under written terms", whose example is m4b-merge, an open-source audiobook tool similar to Liner.

### 2. Per-chapter lengths?

Yes. `GET /api/releases/{id}` returns `chapterDetail.chapters[]` with `title`, `ordinal`, `startOffsetMs`, `lengthMs` and `lengthString`.

For ASIN `B002V0QK4C` (*Wizard's First Rule*) the live response had 50 chapters. Every title and `lengthMs` matched Audnexus exactly. Both sums equal 122,790,390 ms.

What is missing: Audnexus's `brandIntroDurationMs` and `brandOutroDurationMs`. Liner reads these into `DurationTrim`. `ReleaseMatcher` subtracts them from the first and last chapter before it compares lengths. For this book they are 3,970 ms and 4,945 ms. Without them, the first and last file can miss the 6 s fit tolerance. This only matters for short first or last chapters, and only in duration mode. One workaround: estimate the trim from `chapters[0]` when its title is "Opening Credits". That is a guess, not data.

### 3. Lookup by Audible ASIN?

Yes. "To find a Book by Audible ASIN, request `GET /api/audiobooks/external/audible/B00B5HZGUG`." The response is the Book plus `matchedReleaseId`. Then `GET /api/releases/{matchedReleaseId}` returns the chapters. An unknown ASIN returns 404.

That is 2 requests per lookup, the same as Audnexus today. Search does not have to move. The ASIN from Audible's catalog search works as the key.

Coverage: the catalog is community-curated, so a book on Audible may not be in AudiobookDB yet. I checked one well-known title only. I did not measure coverage.

### 4. Narrators, release date, cover art, series?

All present.

- **Narrators:** `release.people[]` where `role.name == "Narrator"` (sample: Sam Tsoutsouvas).
- **Release date:** `release.releaseDate`, an ISO date-time (`2008-10-15T00:00:00Z`). Audnexus gives `2008-10-15T00:00:00.000Z`.
- **Cover:** `book.coverImage` or `release.images[]`. `url` is a storage key and returns 404 on its own. Use `url + "/large.jpg"` (768 px) or `/detail.jpg` (1200 px), or `sourceUrl` for the original. Host: `cdn.audiobookdb.org`.
- **Series:** `book.series[]`, with `series.title` and `position.label` (sample: Sword of Truth, 1). Liner does not use series today.
- **Authors:** on the Book (`book.people[]`, role `Author`), not on the Release. In the sample, the release listed only the narrator.

### 5. Audnexus status

- README (<https://github.com/laxamentumtech/audnexus>) now reads: "AudiobookDB [...] the successor to this API [...] New projects should start there; audnexus remains online and maintained." This is softer than the wording quoted in #43.
- The repo is active: last commit 2026-11-28, release v1.18.0 on 2026-11-15, not archived.
- No shutdown date anywhere.
- One new caution, from AudiobookDB's API guide: "For production or fallback use of Audnexus, we recommend self-hosting rather than assuming access to its public instance; this guide does not offer that instance as a production backend." Liner already uses the public instance on purpose (see the #33 notes in `CLAUDE.md`). This sentence makes that a known, stated risk, not a new decision.
- Both services are run by the same company (Laxamentum Technologies).

## Field mapping

| Liner (`SourceRelease`) | Audnexus field | AudiobookDB field |
|---|---|---|
| `id` (ASIN) | `book.asin` | input ASIN; also `release.external[]` where `category.title == "Audible"` → `itemId` |
| `title` (Album, "Title: Subtitle") | `title`, `subtitle` | `release.title`, `release.subtitle` (same values in sample) |
| `artist` (authors) | `authors[].name` | `book.people[]`, role `Author` → `person.name` (from the ASIN lookup response) |
| `narrators` (Composer) | `narrators[].name` | `release.people[]`, role `Narrator` → `person.name` |
| `date` | `releaseDate` | `release.releaseDate` |
| cover URL | `image` (https) | `book.coverImage.url + "/large.jpg"`, or `sourceUrl` |
| `tracks[].title` | `chapters[].title` | `release.chapterDetail.chapters[].title` |
| `tracks[].durationMs` | `chapters[].lengthMs` | `release.chapterDetail.chapters[].lengthMs` |
| `tracks[].position` | array order | `ordinal` (array is already in order) |
| `durationTrim.introMs` | `brandIntroDurationMs` | **missing** |
| `durationTrim.outroMs` | `brandOutroDurationMs` | **missing** |
| zero tracks (no chapter list) | chapters endpoint returns 404 | `chapterDetail` is `null` or absent |
| series (unused today) | `seriesPrimary.name`, `.position` | `book.series[].series.title`, `.position.label` |

## Shape of the adapter (for later, once an agreement exists)

- Add an `AudiobookDBDetails` client behind `AudibleSource.release` and `coverArt`. Audible search stays. Audnexus stays primary until AudiobookDB is proven.
- Fall back to AudiobookDB only when Audnexus returns a 5xx error, times out, or cannot be reached. Do not fall back on 404 (book not found) or 429 (rate limit). A 404 from Audnexus should not be retried elsewhere silently. A 429 should keep showing as a rate-limit error.
- Send a meaningful `User-Agent` (Liner already sends one). Credit AudiobookDB in the UI with a link, as the terms require.
- Fixtures: the two responses captured for this evaluation (the ASIN lookup and the release) were not saved, because no adapter was built. Capture fresh ones when building it.
- Reuse the existing guards: chapter lengths in range, https-only cover URLs, ASIN validation. Also validate the AudiobookDB release id (a short nanoid) before putting it in a URL path.

## How to apply for an agreement

Use <https://audiobookdb.org> → Help & contact. The guide asks for:

- the app's name, operator, contact, users and launch stage
- user numbers and daily lookup volume
- whether it does on-demand lookups or keeps a preloaded index (Liner: on-demand only, 2 detail requests per Get Tags lookup)
- other data providers (Audible catalog search; Audnexus)
- which fields are kept, and how. For Liner: written into the user's own audio files, with no shared cache, no export and no backups of AudiobookDB data
- any monetization (Liner: none)

## Method

- Read the AudiobookDB API guide, the Terms of Service, `robots.txt` and the OpenAPI spec.
- Read the Audnexus README and recent repo history (`gh api`).
- Made 4 anonymous GET requests with a generic User-Agent and no personal data: AudiobookDB ASIN lookup and release for `B002V0QK4C`, then Audnexus book and chapters for the same ASIN, to compare.
