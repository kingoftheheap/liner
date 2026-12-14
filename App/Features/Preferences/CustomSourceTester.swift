import Foundation
import SwiftUI
import TagSources

/// A value resolved (or not) at one point in a field's trace — three states, not two:
/// a path that found nothing, a path that found a blank string, and a path that found a
/// real value. Collapsing the first two into a single "nothing" would hide a common bug
/// class: a definition whose path is *almost* right (wrong array index, wrong casing)
/// often resolves to `""` rather than truly missing, and that's a different fix than a
/// path that doesn't resolve at all.
enum TraceValue: Equatable {
    case notResolved
    case empty
    case value(String)

    var display: String {
        switch self {
        case .notResolved: String(localized: "— resolved to nothing")
        case .empty: String(localized: "\"\" (empty string)")
        case let .value(string): String(localized: "\"\(string)\"")
        }
    }

    var color: Color {
        switch self {
        case .notResolved: .red
        case .empty: .orange
        case .value: .primary
        }
    }

    fileprivate init(_ string: String?) {
        switch string {
        case nil: self = .notResolved
        case let value?: self = value.isEmpty ? .empty : .value(value)
        }
    }
}

/// One transform's output within a field's trace.
struct TraceStep: Equatable {
    let label: String
    let value: TraceValue
}

/// The full resolution trace for one mapped field on one response item: the path, what it
/// resolved to, what each transform did to that value in order, and the final result —
/// with `finalValue` taken from `CustomTagSource.resolvedString` itself, so what's displayed
/// here is what would actually reach the tag.
struct FieldTrace: Equatable {
    let key: String
    let label: String
    let pathDescription: String
    let rawValue: TraceValue
    let steps: [TraceStep]
    let finalValue: TraceValue
    let usedFallback: Bool
    let fallback: String?
}

/// One parsed response item: the search-result candidate it produced (`nil` if no `id`
/// resolved — `CustomTagSource.searchResult`'s drop rule), plus the trace for every mapped
/// search field on that item.
struct CustomSourceTestItem: Identifiable {
    let id = UUID()
    let candidate: SourceSearchResult?
    let fieldTraces: [FieldTrace]
}

/// A finished test run: the redacted request (never carries the real secret, by
/// construction — see `CustomSourceTester.displayRequest`) plus every parsed item.
struct CustomSourceTestResult {
    let requestURLDisplay: String
    let headersDisplay: [(name: String, value: String)]
    let items: [CustomSourceTestItem]
}

/// Every way a test run can fail to produce a result, kept distinct so the panel can show
/// what actually happened instead of a generic "test failed" (SRC-03 tester requirement).
enum CustomSourceTestError: Error, Equatable {
    case malformedURL
    case insecureURL
    case secretRequired
    case sizeCapExceeded
    case http(Int)
    case rateLimited
    case timeout
    case offline
    case decode
    /// The run was cancelled; never shown to the user.
    case cancelled
    case other(String)

    var message: String {
        switch self {
        case .malformedURL:
            String(localized: "The built request URL is malformed.")
        case .insecureURL:
            String(localized: "The request would not use HTTPS — refused.")
        case .secretRequired:
            String(localized: "Authentication is required, but no secret is saved for this source.")
        case .sizeCapExceeded:
            String(
                localized: "Response exceeded the \(CustomSourceTestRunner.maxResponseBytes / 1_000_000) MB size cap — refused."
            )
        case let .http(status):
            String(localized: "HTTP \(status).")
        case .rateLimited:
            String(localized: "Rate limited (HTTP 429).")
        case .timeout:
            String(localized: "The request timed out.")
        case .offline:
            String(localized: "No internet connection.")
        case .decode:
            String(localized: "The response could not be parsed as JSON.")
        case .cancelled:
            ""
        case let .other(description):
            description
        }
    }
}

/// The tester's own logic (M7c, SRC-03): the always-redacted request display and the
/// per-field resolution trace. Request building, the results filter and field resolution
/// themselves are `CustomTagSource`'s public static helpers, so the tester and the real
/// source run the same code.
enum CustomSourceTester {
    /// Stands in for a real secret in anything displayed on screen. `displayRequest` never
    /// receives the real secret at all — this isn't a find-and-replace redaction, which
    /// could miss an oddly-encoded secret; the display request is built from this
    /// placeholder from the start, so there is nothing real to leak.
    static let redactedPlaceholder = "«redacted»"

    /// The request a run would send, with the secret replaced by `redactedPlaceholder`
    /// unconditionally — whether or not a secret is actually saved — so this function can
    /// never be handed a real secret to leak in the first place.
    static func displayRequest(
        definition: SourceDefinition, query: String
    ) -> (urlText: String, headers: [(name: String, value: String)]) {
        let substituted = CustomTagSource.substitute(
            definition.search.urlTemplate, placeholder: "query", value: query
        )
        guard let baseURL = URL(string: substituted) else {
            return (substituted, [])
        }
        let applied = try? CustomTagSource.applyAuth(
            definition.auth, to: baseURL, secret: { redactedPlaceholder }
        )
        let urlText = applied?.url.absoluteString ?? baseURL.absoluteString
        var headers = definition.search.headers
            .sorted { $0.key < $1.key }
            .map { (name: $0.key, value: $0.value) }
        if let header = applied?.header {
            headers.append(header)
        }
        return (urlText, headers)
    }

    /// Resolves one mapped field on one item, recording the value after every transform in
    /// order — the per-field trace the tester exists to show. `finalValue` comes from
    /// `CustomTagSource.resolvedString`, so it is what that field would actually become.
    static func resolveField(
        key: String, label: String, mapping: FieldMapping, in item: Any
    ) -> FieldTrace {
        let rawString = CustomTagSource.stringValue(mapping.path.resolve(item))

        var steps: [TraceStep] = []
        var current = rawString
        if let startValue = rawString {
            var runningValue = startValue
            for transform in mapping.transforms {
                runningValue = ValueTransform.apply([transform], to: runningValue)
                steps.append(TraceStep(label: transform.label, value: TraceValue(runningValue)))
            }
            current = runningValue
        }

        return FieldTrace(
            key: key, label: label, pathDescription: mapping.path.description,
            rawValue: TraceValue(rawString), steps: steps,
            finalValue: TraceValue(CustomTagSource.resolvedString(mapping, in: item)),
            usedFallback: (current ?? "").isEmpty && mapping.fallback != nil,
            fallback: mapping.fallback
        )
    }

    /// Resolves `spec`'s `resultsPath`/`resultsFilter` and, for every surviving item, the
    /// search-result candidate `CustomTagSource` would build plus the trace of every mapped
    /// field in `fieldOrder`.
    static func parseAndTrace(
        json: Any, spec: RequestSpec, fieldOrder: [(key: String, label: String)]
    ) -> [CustomSourceTestItem] {
        let rawItems = spec.resultsPath.map { $0.resolveArray(json) } ?? [json]
        let items = CustomTagSource.filteredItems(rawItems, filter: spec.resultsFilter)
        return items.map { item in
            let traces = fieldOrder.compactMap { field -> FieldTrace? in
                guard let mapping = spec.fields[field.key] else { return nil }
                return resolveField(key: field.key, label: field.label, mapping: mapping, in: item)
            }
            return CustomSourceTestItem(
                candidate: CustomTagSource.searchResult(from: item, fields: spec.fields),
                fieldTraces: traces
            )
        }
    }
}

/// Runs one real search request for the live tester (M7c, SRC-03) — the only place this
/// milestone's tester touches the network. Deliberately re-executes the request rather than
/// calling `CustomTagSource.search` directly: that method returns only parsed candidates,
/// with no way to get at the raw response `CustomSourceTester.parseAndTrace` needs to build
/// the per-field trace, and a definition being edited (not yet saved) has no `CustomTagSource`
/// instance to call anyway. Each step is `CustomTagSource`'s own; this only maps each step's
/// `SourceError` to the distinct `CustomSourceTestError` the panel shows.
enum CustomSourceTestRunner {
    static let maxResponseBytes = CustomTagSource.maxResponseBytes

    static func run(
        definition: SourceDefinition,
        query: String,
        secret: String?,
        client: HTTPClient,
        rateLimiter: RateLimiter,
        fieldOrder: [(key: String, label: String)]
    ) async -> Result<CustomSourceTestResult, CustomSourceTestError> {
        let spec = definition.search
        guard let baseURL = URL(string: CustomTagSource.substitute(
            spec.urlTemplate, placeholder: "query", value: query
        )) else {
            return .failure(.malformedURL)
        }
        do {
            try CustomTagSource.requireSecureScheme(baseURL)
        } catch {
            return .failure(.insecureURL)
        }

        let applied: (url: URL, header: (name: String, value: String)?)
        do {
            applied = try CustomTagSource.applyAuth(
                definition.auth,
                to: baseURL,
                secret: { secret }
            )
        } catch SourceError.http(401) {
            return .failure(.secretRequired)
        } catch {
            // `applyAuth`'s only other throw is `.decode`, for a URL it couldn't add the
            // query item to. Nothing derived from `error` is used: under `.query` placement
            // a bridged error's description could carry the secret.
            return .failure(.malformedURL)
        }

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await client.get(
                applied.url,
                headers: CustomTagSource.requestHeaders(spec, auth: applied.header),
                limiter: rateLimiter,
                // The size check below reports "too large" on its own, so `get` lets it through.
                maxBytes: .max
            )
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch SourceError.offline {
            return .failure(.offline)
        } catch let urlError as URLError where urlError.code == .timedOut {
            return .failure(.timeout)
        } catch {
            return .failure(.other(Self.networkErrorMessage(for: error)))
        }

        do {
            try CustomTagSource.checkCap(response: response, data: data, maxBytes: maxResponseBytes)
        } catch {
            return .failure(.sizeCapExceeded)
        }
        do {
            try SourceError.check(response)
        } catch SourceError.rateLimited {
            return .failure(.rateLimited)
        } catch {
            return .failure(.http(response.statusCode))
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) else {
            return .failure(.decode)
        }

        let items = CustomSourceTester.parseAndTrace(json: json, spec: spec, fieldOrder: fieldOrder)
        let display = CustomSourceTester.displayRequest(definition: definition, query: query)
        return .success(CustomSourceTestResult(
            requestURLDisplay: display.urlText, headersDisplay: display.headers, items: items
        ))
    }

    /// A fixed message per `URLError.code` (falling back to a fixed message naming the raw
    /// code for one this doesn't special-case), never `error.localizedDescription` or
    /// `String(describing:)`. Both of those read from Foundation/NSError formatting that
    /// isn't contractually guaranteed to omit the failing URL — under `.query` auth
    /// placement that URL could carry the secret. Reading only the `.code` enum keeps every
    /// string that can reach the screen under this file's control instead of Foundation's.
    private static func networkErrorMessage(for error: Error) -> String {
        guard let urlError = error as? URLError else {
            return String(localized: "An unrecognized network error occurred.")
        }
        return switch urlError.code {
        case .notConnectedToInternet: String(localized: "No internet connection.")
        case .cannotFindHost: String(localized: "Couldn't resolve the host.")
        case .cannotConnectToHost: String(localized: "Couldn't connect to the host.")
        case .networkConnectionLost: String(localized: "The network connection was lost.")
        case .dnsLookupFailed: String(localized: "DNS lookup failed.")
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .clientCertificateRejected:
            String(localized: "A secure connection could not be established.")
        case .cancelled: String(localized: "The request was cancelled.")
        default: String(localized: "A network error occurred (code \(urlError.code.rawValue)).")
        }
    }
}

/// The live tester panel embedded in `CustomSourceEditor` (M7c, SRC-03): a sample query
/// against the definition currently being edited, never the saved copy. Refuses to run
/// while the definition fails validation — a network round trip against a definition the
/// runtime would reject anyway just produces a confusing error.
struct CustomSourceTesterPanel: View {
    let model: LibraryModel
    let definition: SourceDefinition
    private let client: HTTPClient = URLSessionHTTPClient()

    @State private var query = ""
    @State private var isRunning = false
    @State private var outcome: Result<CustomSourceTestResult, CustomSourceTestError>?
    /// Held across runs, not rebuilt per tap, so repeated clicks of Run are actually
    /// throttled against each other rather than each starting a fresh, unthrottled limiter.
    @State private var rateLimiter: RateLimiter?

    private var validationErrors: [SourceDefinitionError] {
        model.validationErrors(for: definition)
    }

    var body: some View {
        Section("Test") {
            HStack {
                TextField("Sample query", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { runTest() }
                Button {
                    runTest()
                } label: {
                    if isRunning {
                        ProgressView().controlSize(.small).accessibilityLabel("Testing")
                    } else {
                        Text("Run")
                    }
                }
                .disabled(
                    isRunning || !validationErrors.isEmpty
                        || query.trimmingCharacters(in: .whitespaces).isEmpty
                )
                .help(
                    query.trimmingCharacters(in: .whitespaces).isEmpty
                        ? "Type a sample query first." : ""
                )
            }

            if validationErrors.isEmpty, !isRunning,
               query.trimmingCharacters(in: .whitespaces).isEmpty
            {
                Text("Type a sample query, then click Run.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !validationErrors.isEmpty {
                Text(Self.validationLine(validationErrors))
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if let outcome {
                switch outcome {
                case let .failure(error):
                    Label(Self.failureText(error), systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.red)
                case let .success(result):
                    resultView(result)
                }
            }
        }
    }

    static func validationLine(_ errors: [SourceDefinitionError]) -> String {
        guard let first = errors.first else { return "" }
        return errors.count > 1
            ?
            String(
                localized: "Fix \"\(first.description)\" (and \(errors.count - 1) more) before testing."
            )
            : String(localized: "Fix \"\(first.description)\" before testing.")
    }

    static func failureText(_ error: CustomSourceTestError) -> String {
        if case .http = error {
            return error
                .message + " " + String(localized: "Check the URL template and the auth settings.")
        }
        return error.message
    }

    private func resultView(_ result: CustomSourceTestResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            DisclosureGroup("Request Sent") {
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.requestURLDisplay)
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                    ForEach(Array(result.headersDisplay.enumerated()), id: \.offset) { _, header in
                        Text(verbatim: "\(header.name): \(header.value)")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }

            if result.items.isEmpty {
                Text("No candidates parsed from the response. Check the results path.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(CountText.candidatesParsed(result.items.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(result.items) { item in
                    itemView(item)
                }
            }
        }
        .padding(.top, 4)
    }

    private func itemView(_ item: CustomSourceTestItem) -> some View {
        DisclosureGroup(itemTitle(item)) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(item.fieldTraces, id: \.key) { trace in
                    traceRow(trace)
                }
            }
            .padding(.leading, 4)
        }
    }

    private func itemTitle(_ item: CustomSourceTestItem) -> String {
        guard let candidate = item.candidate else {
            return String(localized: "Dropped — no id resolved")
        }
        let title = candidate.title.isEmpty ? String(localized: "(untitled)") : candidate.title
        let artist = candidate.artist.isEmpty ? String(localized: "(no artist)") : candidate.artist
        return "\(title) — \(artist)"
    }

    private func traceRow(_ trace: FieldTrace) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top) {
                Text(trace.label)
                    .font(.caption.weight(.medium))
                    .frame(width: 90, alignment: .leading)
                Text(trace.pathDescription)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Text("Raw: \(trace.rawValue.display)")
                .font(.caption2)
                .foregroundStyle(trace.rawValue.color)
                .padding(.leading, 90)
            ForEach(Array(trace.steps.enumerated()), id: \.offset) { _, step in
                Text(verbatim: "→ \(step.label): \(step.value.display)")
                    .font(.caption2)
                    .foregroundStyle(step.value.color)
                    .padding(.leading, 98)
            }
            Text(
                trace.usedFallback
                    ? String(
                        localized: "Final: \(trace.finalValue.display) — via fallback \"\(trace.fallback ?? "")\""
                    )
                    : String(localized: "Final: \(trace.finalValue.display)")
            )
            .font(.caption2.weight(.semibold))
            .foregroundStyle(trace.finalValue.color)
            .padding(.leading, 90)
        }
        .padding(.vertical, 2)
    }

    private func runTest() {
        guard !isRunning, validationErrors.isEmpty else { return }
        if rateLimiter == nil {
            rateLimiter = RateLimiter(
                interval: max(
                    definition.minRequestInterval, SourceDefinitionValidator.minimumRequestInterval
                )
            )
        }
        let capturedDefinition = definition
        let capturedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // Read the secret only when this definition sends one (#48).
        let secret = definition.auth == nil ? nil : model.customToken(for: definition.id)
        let limiter = rateLimiter!
        isRunning = true
        outcome = nil
        Task {
            let result = await CustomSourceTestRunner.run(
                definition: capturedDefinition, query: capturedQuery, secret: secret,
                client: client, rateLimiter: limiter, fieldOrder: CustomSourceEditor.searchFields
            )
            isRunning = false
            if case .failure(.cancelled) = result {
                return
            }
            outcome = result
        }
    }
}
