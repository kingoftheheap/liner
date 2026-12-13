import Foundation
import TagSources

/// User-facing text for a failed tag source lookup.
enum SourceErrorMessage {
    static func text(for error: Error, sourceName: String) -> String {
        guard let sourceError = error as? SourceError else {
            return String(localized: "Couldn't reach \(sourceName).")
        }
        switch sourceError {
        case .notFound:
            return String(localized: "No results from \(sourceName).")
        case .decode:
            return String(localized: "\(sourceName) sent a response Liner couldn't read.")
        case .http(401):
            return String(
                localized: "The source rejected the request — check your credentials for \(sourceName) in Settings."
            )
        case let .http(code) where code >= 500:
            return String(localized: "\(sourceName) had a server error (\(code)). Try again later.")
        case let .http(code):
            return String(localized: "\(sourceName) refused the request (\(code)).")
        case .offline:
            return String(
                localized: "Couldn't reach \(sourceName). Check your internet connection."
            )
        case .rateLimited:
            return String(localized: "\(sourceName) is busy. Wait a moment and try again.")
        }
    }
}
