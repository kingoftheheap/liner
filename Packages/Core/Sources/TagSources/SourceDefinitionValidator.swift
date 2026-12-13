import Foundation

/// One validation failure for a `SourceDefinition`. Every case carries the offending
/// path/key so the definition editor and the tag-source sheet can point at the exact field
/// the user got wrong, not just "invalid definition".
public enum SourceDefinitionError: Error, Equatable, CustomStringConvertible {
    public enum Section: String, Equatable, Sendable {
        case search
        case release
    }

    case missingID
    case missingDisplayName
    case invalidID(String)
    case duplicateID(String)
    case missingSearchIDField
    case unknownFieldKey(section: Section, key: String)
    case insecureURLTemplate(section: Section, urlTemplate: String)
    case secretInURLTemplate(section: Section)
    case unknownPlaceholder(section: Section, placeholder: String)
    case missingQueryPlaceholder
    case missingIDPlaceholder
    case wildcardOutsideResultsPath(section: Section, field: String)
    case missingResultsPathForTrackFields
    case invalidRegex(section: Section, field: String, pattern: String)
    case minRequestIntervalTooLow(provided: Double, clampedTo: Double)
    case missingSecretPlaceholder
    case resultsFilterPathHasWildcard(section: Section, path: String)
    case resultsFilterWithoutResultsPath(section: Section)

    public var description: String {
        switch self {
        case .missingID:
            "id is missing or blank"
        case .missingDisplayName:
            "displayName is missing or blank"
        case let .invalidID(id):
            "id '\(id)' is not a valid slug (expected lowercase letters, digits, and hyphens)"
        case let .duplicateID(id):
            "id '\(id)' is already used by another source"
        case .missingSearchIDField:
            "search.fields is missing the required 'id' field"
        case let .unknownFieldKey(section, key):
            "\(section.rawValue).fields['\(key)'] is not a recognized field for \(section.rawValue)"
        case let .insecureURLTemplate(section, urlTemplate):
            "\(section.rawValue).urlTemplate '\(urlTemplate)' must use https"
        case let .secretInURLTemplate(section):
            "\(section.rawValue).urlTemplate must not contain {secret}; secrets must flow through auth"
        case let .unknownPlaceholder(section, placeholder):
            "\(section.rawValue).urlTemplate contains unknown placeholder {\(placeholder)}"
        case .missingQueryPlaceholder:
            "search.urlTemplate is missing the required {query} placeholder"
        case .missingIDPlaceholder:
            "release.urlTemplate is missing the required {id} placeholder"
        case let .wildcardOutsideResultsPath(section, field):
            "\(section.rawValue).fields['\(field)'] uses a [] wildcard, which is only valid in resultsPath"
        case .missingResultsPathForTrackFields:
            "release.resultsPath is required when release.fields defines a track.* field"
        case let .invalidRegex(section, field, pattern):
            "\(section.rawValue).fields['\(field)'] has an uncompilable regex pattern '\(pattern)'"
        case let .minRequestIntervalTooLow(provided, clampedTo):
            "minRequestInterval \(provided) is below the minimum \(clampedTo); it will be clamped to \(clampedTo)"
        case .missingSecretPlaceholder:
            "auth.format is missing the required {secret} placeholder"
        case let .resultsFilterPathHasWildcard(section, path):
            "\(section.rawValue).resultsFilter path '\(path)' must resolve to a single scalar per element (no [] wildcard)"
        case let .resultsFilterWithoutResultsPath(section):
            "\(section.rawValue).resultsFilter requires \(section.rawValue).resultsPath to be set"
        }
    }
}

/// Decides whether a `SourceDefinition` is safe and coherent enough to run. Never throws or
/// returns a bare `Bool` — the caller always gets the full list of what's wrong.
public enum SourceDefinitionValidator {
    public static let minimumRequestInterval = 0.2

    private static let searchFieldKeys: Set<String> = [
        "id",
        "title",
        "artist",
        "date",
        "trackCount",
    ]
    private static let releaseFieldKeys: Set<String> = [
        "title", "artist", "date", "track.position", "track.title", "track.artist", "track.disc",
    ]

    public static func validate(
        _ definition: SourceDefinition, existingIDs: Set<String> = []
    ) -> [SourceDefinitionError] {
        var errors: [SourceDefinitionError] = []

        if isBlank(definition.id) {
            errors.append(.missingID)
        } else {
            if !isSlug(definition.id) {
                errors.append(.invalidID(definition.id))
            }
            if existingIDs.contains(definition.id) {
                errors.append(.duplicateID(definition.id))
            }
        }

        if isBlank(definition.displayName) {
            errors.append(.missingDisplayName)
        }

        errors.append(contentsOf: validateRequestSpec(
            definition.search, section: .search,
            allowedFieldKeys: searchFieldKeys, requiredPlaceholder: "query"
        ))
        errors.append(contentsOf: validateRequestSpec(
            definition.release, section: .release,
            allowedFieldKeys: releaseFieldKeys, requiredPlaceholder: "id"
        ))

        if definition.search.fields["id"] == nil {
            errors.append(.missingSearchIDField)
        }

        let hasTrackField = definition.release.fields.keys.contains { $0.hasPrefix("track.") }
        if hasTrackField, definition.release.resultsPath == nil {
            errors.append(.missingResultsPathForTrackFields)
        }

        // Reports only — the validator has no way to hand back a corrected SourceDefinition,
        // and no runtime to apply the clamp to. The actual `max(value, minimumRequestInterval)`
        // clamp happens where the rate limiter is built (Task 5, CustomTagSource).
        if definition.minRequestInterval < minimumRequestInterval {
            errors.append(.minRequestIntervalTooLow(
                provided: definition.minRequestInterval, clampedTo: minimumRequestInterval
            ))
        }

        if let auth = definition.auth, !auth.format.contains("{secret}") {
            errors.append(.missingSecretPlaceholder)
        }

        return errors
    }

    private static func validateRequestSpec(
        _ spec: RequestSpec,
        section: SourceDefinitionError.Section,
        allowedFieldKeys: Set<String>,
        requiredPlaceholder: String
    ) -> [SourceDefinitionError] {
        var errors: [SourceDefinitionError] = []

        if !spec.urlTemplate.lowercased().hasPrefix("https://") {
            errors.append(.insecureURLTemplate(section: section, urlTemplate: spec.urlTemplate))
        }

        let placeholders = placeholders(in: spec.urlTemplate)
        if placeholders.contains("secret") {
            errors.append(.secretInURLTemplate(section: section))
        }
        for placeholder in placeholders
            where placeholder != requiredPlaceholder && placeholder != "secret"
        {
            errors.append(.unknownPlaceholder(section: section, placeholder: placeholder))
        }
        if !placeholders.contains(requiredPlaceholder) {
            errors.append(section == .search ? .missingQueryPlaceholder : .missingIDPlaceholder)
        }

        for (key, mapping) in spec.fields.sorted(by: { $0.key < $1.key }) {
            if !allowedFieldKeys.contains(key) {
                errors.append(.unknownFieldKey(section: section, key: key))
            }
            if mapping.path.containsArrayWildcard {
                errors.append(.wildcardOutsideResultsPath(section: section, field: key))
            }
            for transform in mapping.transforms {
                if let pattern = uncompilableRegexPattern(in: transform) {
                    errors.append(.invalidRegex(section: section, field: key, pattern: pattern))
                }
            }
        }

        if !spec.resultsFilter.isEmpty, spec.resultsPath == nil {
            errors.append(.resultsFilterWithoutResultsPath(section: section))
        }
        for condition in spec.resultsFilter where condition.path.containsArrayWildcard {
            errors.append(.resultsFilterPathHasWildcard(
                section: section, path: condition.path.description
            ))
        }

        return errors
    }

    private static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Not private: reused by `SourceDefinitionStore.save`, which needs the same slug rule
    /// before using an id as a path component.
    static func isSlug(_ id: String) -> Bool {
        id.range(of: "^[a-z0-9-]+$", options: .regularExpression) != nil
    }

    private static func placeholders(in urlTemplate: String) -> Set<String> {
        guard let regex = try? NSRegularExpression(pattern: #"\{([a-zA-Z]+)\}"#) else { return [] }
        let range = NSRange(urlTemplate.startIndex..., in: urlTemplate)
        let matches = regex.matches(in: urlTemplate, range: range)
        return Set(matches.compactMap { match -> String? in
            guard let groupRange = Range(match.range(at: 1), in: urlTemplate) else { return nil }
            return String(urlTemplate[groupRange])
        })
    }

    private static func uncompilableRegexPattern(in transform: ValueTransform) -> String? {
        switch transform {
        case let .regexReplace(pattern, _), let .regexExtract(pattern, _):
            (try? NSRegularExpression(pattern: pattern)) == nil ? pattern : nil
        default:
            nil
        }
    }
}
