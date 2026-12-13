import Foundation

/// A user-defined declarative custom online tag source (M7c, SRC-03) — data, never code.
/// The only capability a definition grants is an HTTPS request to a URL the user typed, which
/// `SourceDefinitionValidator` checks for coherence and safety before it can run.
public struct SourceDefinition: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var displayName: String
    public var search: RequestSpec
    public var release: RequestSpec
    public var cover: CoverSpec?
    public var auth: AuthSpec?
    public var minRequestInterval: Double

    public init(
        id: String,
        displayName: String,
        search: RequestSpec,
        release: RequestSpec,
        cover: CoverSpec? = nil,
        auth: AuthSpec? = nil,
        minRequestInterval: Double = 1.0
    ) {
        self.id = id
        self.displayName = displayName
        self.search = search
        self.release = release
        self.cover = cover
        self.auth = auth
        self.minRequestInterval = minRequestInterval
    }
}

/// One HTTP request template — search or release — plus the field mappings used to pull
/// values out of its response. `fields` is keyed by the fixed vocabulary
/// `SourceDefinitionValidator` checks against (e.g. `"id"`, `"track.position"`); an unknown
/// key decodes fine (so a partly-wrong definition still loads) but is a validation error.
public struct RequestSpec: Codable, Sendable, Equatable {
    public var urlTemplate: String
    public var headers: [String: String]
    public var resultsPath: ValuePath?
    public var fields: [String: FieldMapping]
    /// A flat AND-list of conditions applied to each element under `resultsPath` before it's
    /// used — a *selector*, the same category of thing as `resultsPath` itself: no boolean
    /// nesting, no path-to-path comparison, no computed operands. Absent on decode -> `[]`, so
    /// every already-saved definition still loads.
    ///
    /// Filters only the array `resultsPath` resolves — never the field mappings whose `path`
    /// resolves against the whole response root (e.g. release-level `title`/`artist`, or a
    /// `.path` cover like the iTunes starter's `results[0].artworkUrl100`). Those keep seeing
    /// the unfiltered response; `resultsFilter` has no effect on them.
    public var resultsFilter: [FilterCondition]

    public init(
        urlTemplate: String,
        headers: [String: String],
        resultsPath: ValuePath?,
        fields: [String: FieldMapping],
        resultsFilter: [FilterCondition] = []
    ) {
        self.urlTemplate = urlTemplate
        self.headers = headers
        self.resultsPath = resultsPath
        self.fields = fields
        self.resultsFilter = resultsFilter
    }
}

/// One condition in a `RequestSpec.resultsFilter` AND-list: the element's value at `path`,
/// stringified, compared to a literal `value`. Deliberately not a general predicate —
/// widening `FilterOperator` later is fine, but no nesting, no path-to-path comparison, and
/// no computed operands on either side.
///
/// A `path` that doesn't resolve on an element (missing key, `null`, wrong type) is treated as
/// the empty string, the same "absent -> blank" rule `CustomTagSource` uses elsewhere — not a
/// third outcome. So `value: ""` matches elements missing the discriminator entirely, and
/// `.notEquals` against any non-empty `value` keeps them (an element lacking the path is never
/// treated as equal to a real value).
public struct FilterCondition: Codable, Sendable, Equatable {
    public var path: ValuePath
    public var op: FilterOperator
    public var value: String

    public init(path: ValuePath, op: FilterOperator, value: String) {
        self.path = path
        self.op = op
        self.value = value
    }
}

public enum FilterOperator: String, Codable, Sendable, Equatable {
    case equals
    case notEquals
}

/// How to pull one field's value out of a response: where it lives (`path`), how to clean it
/// up (`transforms`, applied in order), and what to use if resolution yields nothing.
public struct FieldMapping: Codable, Sendable, Equatable {
    public var path: ValuePath
    public var transforms: [ValueTransform]
    public var fallback: String?

    public init(path: ValuePath, transforms: [ValueTransform], fallback: String? = nil) {
        self.path = path
        self.transforms = transforms
        self.fallback = fallback
    }
}

/// Where and how to send a secret (a personal access token, held in the Keychain — never in
/// the definition itself) on each request. `format` is a template containing `{secret}`,
/// e.g. `"Bearer {secret}"`.
public struct AuthSpec: Codable, Sendable, Equatable {
    public enum Placement: String, Codable, Sendable {
        case header
        case query
    }

    public var placement: Placement
    public var name: String
    public var format: String
    public var required: Bool

    public init(placement: Placement, name: String, format: String, required: Bool) {
        self.placement = placement
        self.name = name
        self.format = format
        self.required = required
    }
}

/// A cover URL resolved from the release response, plus an ordered transform pipeline applied
/// to it (e.g. rewriting a thumbnail URL to a larger size). Deliberately its own type rather
/// than reusing `FieldMapping`: a `FieldMapping` transform produces a string that lands in a
/// tag, but this produces a URL the app then fetches — a different risk class — so the
/// URL invariant enforced in `CustomTagSource` needs a place to live that a future change to
/// `FieldMapping` can't bypass.
public struct CoverPathSpec: Codable, Sendable, Equatable {
    public var path: ValuePath
    public var transforms: [ValueTransform]

    public init(path: ValuePath, transforms: [ValueTransform] = []) {
        self.path = path
        self.transforms = transforms
    }
}

/// Where cover art comes from: a value resolved from the release response, or a URL template
/// (e.g. filled in from the matched release id).
public enum CoverSpec: Codable, Sendable, Equatable {
    case path(CoverPathSpec)
    case template(String)

    private enum CodingKeys: String, CodingKey {
        case path
        case template
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let coverPath = try? container.decode(CoverPathSpec.self, forKey: .path) {
            self = .path(coverPath)
        } else if let template = try container.decodeIfPresent(String.self, forKey: .template) {
            self = .template(template)
        } else {
            throw DecodingError.dataCorruptedError(
                forKey: .path, in: container,
                debugDescription: "CoverSpec requires either 'path' or 'template'"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .path(coverPath):
            try container.encode(coverPath, forKey: .path)
        case let .template(template):
            try container.encode(template, forKey: .template)
        }
    }
}
