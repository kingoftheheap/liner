import MetaCore
import SwiftUI
import TagSources

/// Look up a release online and apply its tags/cover art to the selection (SRC-04):
/// search → pick a result → preview the per-file match (SRC-05) → apply. Follows the
/// same phase-driven, before→after preview pattern as `QuickActionsPanel` /
/// `TrackNumberPanel`.
struct TagSourceSheet: View {
    @Bindable var model: LibraryModel
    @Environment(\.dismiss) private var dismiss

    /// The resolved source for this sheet session, held so search → release → coverArt
    /// share one instance (and thus one rate limiter) rather than each rebuilding a fresh
    /// one from `model.availableSources` (SRC-06).
    @State private var source: (any TagSource)?
    @State private var selectedSourceID: String = "musicbrainz"
    /// The sources offered, built once when the sheet appears. Building them on every redraw
    /// would run Keychain presence checks and create new source instances each time (#48).
    @State private var sources: [any TagSource] = []

    enum Phase {
        case search
        case results
        case preview
        case split
    }

    @State private var phase: Phase = .search
    /// In-flight lookups, cancelled on dismiss and when a new one replaces them.
    @State private var searchTask: Task<Void, Never>?
    @State private var releaseTask: Task<Void, Never>?
    /// Fetches the cover when "Include cover art" is ticked and none is loaded (#97).
    @State private var coverTask: Task<Void, Never>?
    @State private var isFetchingCover = false
    @State private var coverError: String?
    /// Looks up the first results' song lists after a search (`EditionCheck`).
    @State private var editionTask: Task<Void, Never>?
    /// Per result id: how its song list fits the files, and the release looked up
    /// (reused when that result is picked).
    @State private var editionFits: [String: EditionFit] = [:]
    @State private var checkedReleases: [String: SourceRelease] = [:]
    /// Results still waiting for their song list.
    @State private var pendingEditionIDs: Set<String> = []
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @State private var results: [SourceSearchResult] = []
    @State private var release: SourceRelease?
    @State private var cover: Data?
    @State private var plan: MatchPlan?
    @State private var fields = LibraryModel.ReleaseFieldOptions()
    @State private var includeCover = true
    /// Files ticked for apply in duration mode (default: every pair whose length fits).
    @State private var includedFiles: Set<URL> = []
    @State private var isLoading = false
    @State private var loadingLabel = String(localized: "Searching…")
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Get Tags — \(model.targetScopeLabel(model.actionTargets.count))")
                .font(.headline)

            switch phase {
            case .search: searchView
            case .results: resultsView
            case .preview: previewView
            case .split:
                if let release, let plan {
                    SplitChaptersView(
                        model: model, release: release, files: model.splitOrder(plan.orderedFiles),
                        fields: fields,
                        cover: includeCover ? cover : nil,
                        back: { phase = .preview }, close: { dismiss() }
                    )
                }
            }
        }
        .padding(20)
        // Resizable: never smaller than the original fixed size, so nothing clips at
        // larger text sizes (NFR-04). A sheet's window is resizable only with
        // .fitted sizing; without it SwiftUI ignores the max sizes.
        .frame(
            minWidth: 700, idealWidth: 700, maxWidth: .infinity,
            minHeight: 540, idealHeight: 540, maxHeight: .infinity
        )
        .presentationSizing(.fitted)
        .defaultFocus($searchFocused, true)
        .onAppear {
            query = defaultQuery()
            sources = model.availableSources
            selectedSourceID = model.initialSourceID(in: sources)
            source = sources.first { $0.id == selectedSourceID }
            // A pre-filled search runs straight away, so the sheet opens on the results.
            if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                runSearch()
            }
        }
        .onDisappear { cancelLookups() }
        .onChange(of: selectedSourceID) {
            // Keep the instance picked in onAppear (one rate limiter per lookup).
            guard source?.id != selectedSourceID else { return }
            source = sources.first { $0.id == selectedSourceID }
            model.lastSourceID = selectedSourceID
            // On the results screen, switching source searches it with the same text.
            if phase == .results, !query.trimmingCharacters(in: .whitespaces).isEmpty {
                results = [] // don't show the previous source's results under the new one
                runSearch()
            } else if isLoading {
                // A search of the previous source is still running: stop it, so its
                // results don't appear under the new source (#97).
                cancelLookups()
                isLoading = false
            }
        }
    }

    // MARK: Search

    /// Source picker, search text and Search button, shown on both the search and the
    /// results screens so a wrong guess can be fixed without going back.
    private var searchControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker("Source", selection: $selectedSourceID) {
                    ForEach(sources, id: \.id) { available in
                        Text(available.displayName).tag(available.id)
                    }
                }
                .frame(maxWidth: 220)

                TextField(
                    selectedSourceID == "audible"
                        ? "Book title or author"
                        : "Artist and album, e.g. Radiohead OK Computer",
                    text: $query
                )
                .textFieldStyle(.roundedBorder)
                .focused($searchFocused)
                .onSubmit { runSearch() }

                Button("Search") { runSearch() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || isLoading)
            }

            if !sources.contains(where: { $0.id == "discogs" }) {
                Text("Add a Discogs token in Settings (⌘,) to search Discogs.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var searchView: some View {
        VStack(alignment: .leading, spacing: 12) {
            searchControls

            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }

            Spacer()

            HStack {
                if isLoading {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel("Searching")
                    Text("Searching…").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .cancel) { cancelLookups(); dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    private func cancelLookups() {
        searchTask?.cancel()
        releaseTask?.cancel()
        coverTask?.cancel()
        stopEditionCheck()
    }

    /// The files Get Tags will tag.
    private var fileCount: Int {
        model.actionTargets.count
    }

    /// Green only when a result's song list is exactly the files: every file named and no
    /// other tracks, so a deluxe edition that also holds them stays grey.
    /// A lookup stopped because a newer one replaced it, or the sheet closed (#97).
    static func isCancellation(_ error: any Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    /// The cover must be fetched: the box is ticked, the release has one, and none is
    /// loaded or loading. Ticking the box again after a pick with it off lands here (#97).
    static func needsCoverFetch(
        includeCover: Bool, cover: Data?, release: SourceRelease?, fetching: Bool
    ) -> Bool {
        includeCover && cover == nil && !fetching && release?.coverArtAvailable == true
    }

    /// Fetches the release's cover. A failure is shown under the box and unticks it, so
    /// Apply never writes "no cover" while the box says one is included.
    private func fetchCover(for release: SourceRelease) {
        guard let source else { return }
        coverTask?.cancel()
        coverError = nil
        isFetchingCover = true
        coverTask = Task {
            do {
                let art = try await source.coverArt(releaseID: release.id)
                guard !Task.isCancelled else { return }
                isFetchingCover = false
                if let art {
                    cover = art
                } else {
                    coverError = String(localized: "This release has no cover art to download.")
                    includeCover = false
                }
            } catch {
                guard !Task.isCancelled, !Self.isCancellation(error) else { return }
                isFetchingCover = false
                coverError = String(
                    localized: "Couldn't get the cover art: \(SourceErrorMessage.text(for: error, sourceName: source.displayName))"
                )
                includeCover = false
            }
        }
    }

    static func matchColor(_ fit: EditionFit, fileCount: Int) -> Color {
        fit.isExact(fileCount: fileCount) ? .green : .secondary
    }

    private func stopEditionCheck() {
        editionTask?.cancel()
        pendingEditionIDs = []
    }

    /// Looks up the song lists of the first results not yet checked, one at a time, so each
    /// can say how many of the files it names. Not for audiobooks: chapter titles don't
    /// match file names.
    private func startEditionCheck() {
        stopEditionCheck()
        let files = model.actionTargets
        guard let source, source.id != "audible", !files.isEmpty else { return }
        let ids = results.prefix(EditionCheck.limit).map(\.id).filter { editionFits[$0] == nil }
        guard !ids.isEmpty else { return }
        pendingEditionIDs = Set(ids)
        editionTask = Task {
            await EditionCheck
                .run(resultIDs: ids, source: source, files: files) { id, release, fit in
                    editionFits[id] = fit
                    checkedReleases[id] = release
                    pendingEditionIDs.remove(id)
                }
            if !Task.isCancelled { pendingEditionIDs = [] }
        }
    }

    private func runSearch() {
        guard let source else { return }
        errorText = nil
        loadingLabel = String(localized: "Searching…")
        isLoading = true
        let text = query
        searchTask?.cancel()
        stopEditionCheck()
        editionFits = [:]
        checkedReleases = [:]
        searchTask = Task {
            do {
                let found = try await source.search(text)
                // A newer search replaced this one; it owns the spinner and the results.
                guard !Task.isCancelled else { return }
                isLoading = false
                results = found
                phase = .results
                startEditionCheck()
            } catch {
                guard !Task.isCancelled, !Self.isCancellation(error) else { return }
                isLoading = false
                errorText = SourceErrorMessage.text(
                    for: error,
                    sourceName: source.displayName
                )
            }
        }
    }

    // MARK: Results

    private var resultsView: some View {
        VStack(alignment: .leading, spacing: 12) {
            searchControls

            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }

            if results.isEmpty {
                if !isLoading {
                    Text("No matches. Try fewer words, or search by album or book title only.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(results, id: \.id) { result in
                            Button { pick(result) } label: {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(result.title).font(.callout)
                                        Text(result.artist)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        if let fit = editionFits[result.id] {
                                            Text(CountText.matchesFiles(
                                                fit.found, of: fileCount,
                                                otherTracks: fit.otherTracks
                                            ))
                                            .font(.caption)
                                            .foregroundStyle(Self.matchColor(
                                                fit,
                                                fileCount: fileCount
                                            ))
                                        }
                                        if pendingEditionIDs.contains(result.id) {
                                            Text("Checking songs…")
                                                .font(.caption)
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                    Spacer()
                                    if let date = result.date {
                                        Text(date).font(.caption).foregroundStyle(.secondary)
                                    }
                                    if let trackCount = result.trackCount {
                                        Text(CountText.tracks(trackCount))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .frame(width: 70, alignment: .trailing)
                                    }
                                }
                                .contentShape(Rectangle())
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                            Divider()
                        }
                    }
                }
                .frame(minHeight: 300)
                .disabled(isLoading)
            }

            HStack {
                if isLoading {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel("Loading")
                    Text(loadingLabel).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .cancel) { cancelLookups(); dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    private func pick(_ result: SourceSearchResult) {
        guard let source else { return }
        errorText = nil
        loadingLabel = String(localized: "Loading release…")
        isLoading = true
        releaseTask?.cancel()
        // The pick's own lookup shouldn't wait behind the song-list checks.
        stopEditionCheck()
        let checked = checkedReleases[result.id]
        releaseTask = Task {
            do {
                let fetchedRelease = if let checked { checked } else {
                    try await source.release(result.id)
                }
                guard !Task.isCancelled else { return }
                isLoading = false
                release = fetchedRelease
                cover = nil
                coverTask?.cancel()
                isFetchingCover = false
                coverError = nil
                if Self.needsCoverFetch(includeCover: includeCover, cover: nil,
                                        release: fetchedRelease, fetching: false)
                {
                    fetchCover(for: fetchedRelease)
                }
                let newPlan = ReleaseMatcher.plan(
                    release: fetchedRelease,
                    files: model.actionTargets
                )
                plan = newPlan
                includedFiles = Set(newPlan.pairs
                    .filter { $0.fits != false && !$0.isAmbiguous }.map(\.fileURL))
                phase = .preview
            } catch {
                guard !Task.isCancelled, !Self.isCancellation(error) else { return }
                isLoading = false
                errorText = SourceErrorMessage.text(
                    for: error,
                    sourceName: source.displayName
                )
            }
        }
    }

    // MARK: Preview

    @ViewBuilder private var previewView: some View {
        if let release, let plan {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(release.title).font(.callout).bold()
                    Text(release.artist).font(.caption).foregroundStyle(.secondary)
                }

                fieldToggles

                if release.coverArtAvailable {
                    HStack(spacing: 8) {
                        Toggle("Include cover art", isOn: $includeCover)
                        if isFetchingCover {
                            ProgressView().controlSize(.small)
                                .accessibilityLabel("Getting cover art")
                            Text("Getting cover art…").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .onChange(of: includeCover) { _, ticked in
                        if ticked { coverError = nil }
                        if Self.needsCoverFetch(includeCover: ticked, cover: cover,
                                                release: release, fetching: isFetchingCover)
                        {
                            fetchCover(for: release)
                        }
                    }
                    if let coverError {
                        Label(coverError, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(.orange)
                    }
                }

                if let message = modeMessage(plan) {
                    // Files that don't line up are a warning (triangle); the others are notes.
                    let isWarning = plan.mode == .bookLevelOnly(.chaptersDoNotFit)
                    Label(
                        message,
                        systemImage: isWarning ? "exclamationmark.triangle" : "info.circle"
                    )
                    .font(.callout)
                    .foregroundStyle(
                        Self.noteIsRed(plan.mode) ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary)
                    )
                }

                // What each warning mark in the list means, so it doesn't depend on hovering.
                ForEach(Self.warningNotes(plan.pairs), id: \.self) { note in
                    Label(note, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }

                if LibraryModel.canSplit(release, plan: plan) {
                    Button("Split by chapters…") { phase = .split }
                        .disabled(isFetchingCover) // the split writes the cover too
                }

                Divider()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Self.inListOrder(plan.pairs, list: model.tracks.map(\.url)),
                                id: \.fileURL)
                        { pair in
                            HStack(spacing: 10) {
                                if showsLengths(plan.mode) {
                                    Toggle(
                                        "Include \(pair.fileURL.lastPathComponent)",
                                        isOn: includedBinding(pair.fileURL)
                                    )
                                    .toggleStyle(.checkbox)
                                    .labelsHidden()
                                }
                                HStack(spacing: 10) {
                                    if pair.fits == false {
                                        warningMark("Length doesn't match this chapter")
                                    }
                                    if pair.isAmbiguous {
                                        warningMark(
                                            "Another file or chapter has almost the same length. Listen to this file, then tick it if the chapter is right."
                                        )
                                    }
                                    if Self.titleIsDoubtful(pair) {
                                        warningMark(
                                            "This file's title or name doesn't match the track"
                                        )
                                    }
                                    Text(pair.fileURL.lastPathComponent)
                                        .frame(width: 200, alignment: .leading)
                                        .lineLimit(1).truncationMode(.middle)
                                        .foregroundStyle(.secondary)
                                        .help(pair.fileURL.lastPathComponent)
                                    Image(systemName: "arrow.right").font(.caption)
                                        .foregroundStyle(.tertiary)
                                        .accessibilityHidden(true)
                                    Text(pair.track.title)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .lineLimit(1)
                                        .help(pair.track.title)
                                    if showsLengths(plan.mode) {
                                        Text(lengthText(pair, release: release))
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel(previewRowLabel(
                                    pair,
                                    release: release,
                                    plan: plan
                                ))
                            }
                            .font(.callout)
                        }

                        if !plan.unmatchedFiles.isEmpty || !plan.unmatchedTracks.isEmpty {
                            Divider().padding(.vertical, 4)
                            if !plan.unmatchedFiles.isEmpty {
                                Text(
                                    "\(unmatchedFilesLabel(plan, release: release)) \(Self.inListOrder(plan.unmatchedFiles, list: model.tracks.map(\.url)).map(\.lastPathComponent).joined(separator: ", "))"
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                            if !plan.unmatchedTracks.isEmpty {
                                Text(
                                    "Unmatched tracks: \(plan.unmatchedTracks.map(\.title).joined(separator: ", "))"
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(minHeight: 200)

                HStack {
                    Text(model.targetScopeLabel(model.actionTargets.count))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Back") {
                        phase = .results
                        startEditionCheck()
                    }
                    Button("Cancel", role: .cancel) { cancelLookups(); dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button("Apply") {
                        model.applyReleaseMatch(
                            plan, release: release, fields: fields,
                            cover: includeCover ? cover : nil,
                            includedFiles: showsLengths(plan.mode) ? includedFiles : nil
                        )
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                    // Wait for the cover, so Apply doesn't write tags without it.
                    .disabled(!canApply(plan) || isFetchingCover)
                }
            }
        } else {
            Text("No release selected.")
                .foregroundStyle(.secondary)
        }
    }

    private var fieldToggles: some View {
        HStack {
            Toggle("Title", isOn: $fields.title)
            Toggle("Artist", isOn: $fields.artist)
            Toggle("Album", isOn: $fields.album)
            Toggle("Album Artist", isOn: $fields.albumArtist)
            Toggle("Date", isOn: $fields.date)
            Toggle("Track", isOn: $fields.track)
            if release?.isAudiobook == true {
                Toggle("Narrator → Composer", isOn: $fields.narrator)
            } else {
                Toggle("Disc", isOn: $fields.disc)
            }
        }
        .toggleStyle(.checkbox)
        .font(.caption)
    }

    // MARK: Helpers

    /// Prefill from the selection's common ARTIST + ALBUM, so a typical lookup needs
    /// no typing.
    private func defaultQuery() -> String {
        let targets = model.actionTargets
        let artist = targets.compactMap { $0.tags.first(TagKey.artist) }.first
        let album = targets.compactMap { $0.tags.first(TagKey.album) }.first
        if artist == nil, album == nil {
            return FilenameHints.searchQuery(from: targets.map(\.url)) ?? ""
        }
        return [artist, album].compactMap(\.self).joined(separator: " ")
    }

    private func includedBinding(_ url: URL) -> Binding<Bool> {
        Binding(
            get: { includedFiles.contains(url) },
            set: { on in
                if on {
                    includedFiles.insert(url)
                } else {
                    includedFiles.remove(url)
                }
            }
        )
    }

    private func modeMessage(_ plan: MatchPlan) -> String? {
        Self.modeMessage(plan.mode, orderIsKnown: model.fileOrderIsKnown(plan.orderedFiles))
    }

    /// Red for files that don't line up, and for chapter-range titles, which are easy to
    /// misread as wrong; the other notes are grey.
    static func noteIsRed(_ mode: MatchMode) -> Bool {
        mode == .bookLevelOnly(.chaptersDoNotFit) || mode == .byChapterGroups
    }

    /// The preview's note for a match mode; `orderIsKnown` is read only for files that
    /// don't line up.
    /// A pair matched by tags or order whose file title or name scores below this against the
    /// track's title is marked as doubtful.
    static let doubtfulTitleScore = 0.6

    static func titleIsDoubtful(_ pair: MatchPair) -> Bool {
        pair.fits == nil && pair.confidence < doubtfulTitleScore
    }

    /// One note per kind of warning mark in the preview list, with how many rows carry it.
    /// The preview lists files in the file list's order, whatever the release's track
    /// order (#106). Files not in the list keep their order, after the rest.
    static func inListOrder(_ pairs: [MatchPair], list: [URL]) -> [MatchPair] {
        inListOrder(pairs, list: list, url: \.fileURL)
    }

    static func inListOrder(_ files: [URL], list: [URL]) -> [URL] {
        inListOrder(files, list: list, url: \.self)
    }

    private static func inListOrder<Item>(
        _ items: [Item], list: [URL], url: (Item) -> URL
    ) -> [Item] {
        var position: [URL: Int] = [:]
        for (index, file) in list.enumerated() where position[file] == nil {
            position[file] = index
        }
        return items.enumerated().sorted {
            (position[url($0.element)] ?? list.count, $0.offset)
                < (position[url($1.element)] ?? list.count, $1.offset)
        }.map(\.element)
    }

    static func warningNotes(_ pairs: [MatchPair]) -> [String] {
        let doubtful = pairs.count(where: titleIsDoubtful)
        let wrongLength = pairs.count { $0.fits == false }
        let ambiguous = pairs.count(where: \.isAmbiguous)
        var notes: [String] = []
        if doubtful > 0 { notes.append(CountText.titlesDontMatch(doubtful)) }
        if wrongLength > 0 { notes.append(CountText.lengthsDontMatch(wrongLength)) }
        if ambiguous > 0 { notes.append(CountText.lengthsAmbiguous(ambiguous)) }
        return notes
    }

    /// A row's orange mark. Its hover area is larger than the symbol, and the note above the
    /// list says the same thing, for anyone who doesn't hover.
    private func warningMark(_ help: LocalizedStringKey) -> some View {
        Image(systemName: "exclamationmark.triangle")
            .foregroundStyle(.orange)
            .padding(3)
            .contentShape(Rectangle())
            .help(help)
    }

    static func modeMessage(_ mode: MatchMode, orderIsKnown: @autoclosure () -> Bool) -> String? {
        switch mode {
        case .bookLevelOnly(.noChapters):
            String(localized: "No chapter list available for this book.")
        case .bookLevelOnly(.chaptersDoNotFit) where !orderIsKnown():
            String(
                localized: "These files don't line up with the book's chapters, and their names and Track tags don't give an order — only book details will be written."
            )
        case .bookLevelOnly(.chaptersDoNotFit):
            String(
                localized: "These files don't line up with the book's chapters — only book details and track order will be written."
            )
        case .byChapterGroups:
            // The titles name chapter ranges and no warning shows, so say why and what to do.
            String(
                localized: "Each file holds several chapters, so its title names the first and last, like “Chapter 5 – Chapter 8”. To make one file per chapter, use Split by chapters below."
            )
        case .byLength:
            String(
                localized: "The file names don't give an order, so each file was matched to the chapter of the same length."
            )
        case .byTagsOrOrder, .byDuration:
            nil
        }
    }

    /// One VoiceOver sentence for a preview row (the include checkbox stays separate).
    private func previewRowLabel(_ pair: MatchPair, release: SourceRelease,
                                 plan: MatchPlan) -> String
    {
        var label =
            String(localized: "\(pair.fileURL.lastPathComponent), becomes \(pair.track.title)")
        if pair.fits == false {
            label += ", " + String(localized: "Length doesn't match this chapter")
        } else if pair.isAmbiguous {
            label += ", " +
                String(localized: "Another file or chapter has almost the same length")
        } else if Self.titleIsDoubtful(pair) {
            label += ", " + String(localized: "This file's title or name doesn't match the track")
        }
        if showsLengths(plan.mode) {
            let length = lengthText(pair, release: release)
            if !length.isEmpty {
                label += ", \(length)"
            }
        }
        return label
    }

    private func showsLengths(_ mode: MatchMode) -> Bool {
        mode == .byDuration || mode == .byLength || mode == .byChapterGroups
    }

    private func canApply(_ plan: MatchPlan) -> Bool {
        if case .bookLevelOnly = plan.mode {
            return true
        }
        return !plan.pairs.isEmpty
    }

    /// For an audiobook, unmatched files still get book details and cover (any mode).
    private func unmatchedFilesLabel(_: MatchPlan, release: SourceRelease) -> String {
        if release.isAudiobook {
            return String(
                localized: "Unmatched files (book details and cover only, no chapter title):"
            )
        }
        return String(localized: "Unmatched files:")
    }

    /// "file / chapter" lengths; empty when either length is missing.
    private func lengthText(_ pair: MatchPair, release _: SourceRelease) -> String {
        let fileMs = model.actionTargets.first { $0.url == pair.fileURL }?.durationMs
        guard let fileMs, let chapterMs = pair.track.durationMs else {
            return ""
        }
        return "\(clock(fileMs)) / \(clock(chapterMs))"
    }

    private func clock(_ ms: Int) -> String {
        let total = ms / 1000
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%02d:%02d", m, s)
    }
}
