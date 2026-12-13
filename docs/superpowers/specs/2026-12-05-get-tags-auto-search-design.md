# Get Tags auto-search — short design

**Intent:** save the Search click on every lookup. The search box is usually pre-filled (tags, filenames, or folder name), and the source is remembered, so the first search is usually the right one.

**Approaches (user picked 1):**
1. Auto-search on open, and show the source picker, search box and Search button above the results, so a wrong source or wrong text is fixed in place. Chosen.
2. Auto-search only. Rejected: a wrong guess costs a Back click, one more than before.
3. Also auto-pick the top result. Rejected: the first result is often another edition, and a one-click lookup is deliberately deferred (CLAUDE.md).

**Behavior:**
- Sheet opens with a non-blank query → the search runs at once; the sheet shows the results when it returns. Blank query → search screen as before.
- Results screen: source picker + search box + Search button on top. Return or Search re-runs; changing the source on the results screen clears the old results and searches the new source with the same text.
- The results screen's Back button is removed (the controls it led to are now on the same screen). Preview's Back still returns to results.
- Closing the sheet cancels any search in flight (as before). Changing the source in `onAppear` keeps the instance it picked, so one lookup keeps one rate limiter.

**Not covered:** SwiftUI sheets are checked by hand (CLAUDE.md testing layers); no new automated test. Manual scripts updated: `docs/audiobook-manual-verification.md`, `docs/m7c-manual-verification.md`.
