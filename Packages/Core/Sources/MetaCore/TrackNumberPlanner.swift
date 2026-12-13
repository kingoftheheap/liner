import Foundation

/// Numbering options (NUM-03).
public struct TrackNumberOptions: Sendable, Equatable {
    public var start: Int
    /// Zero-pad width; 0 means no padding.
    public var padding: Int
    /// Write `n/total` instead of just `n`.
    public var includeTotal: Bool
    /// Reorder by detected chapter markers (front matter first, numbered ascending,
    /// back matter last) before numbering. Off keeps the list's current order.
    public var reorderByDetected: Bool

    public init(
        start: Int = 1,
        padding: Int = 2,
        includeTotal: Bool = false,
        reorderByDetected: Bool = false
    ) {
        self.start = start
        self.padding = padding
        self.includeTotal = includeTotal
        self.reorderByDetected = reorderByDetected
    }
}

/// A proposed track number for one file, with the marker that was detected (for
/// display). The number is editable before applying.
public struct TrackNumberProposal: Sendable, Equatable, Identifiable {
    public var id: URL {
        url
    }

    public let url: URL
    public let fileName: String
    public let detectedLabel: String?
    public var number: Int

    public init(url: URL, fileName: String, detectedLabel: String?, number: Int) {
        self.url = url
        self.fileName = fileName
        self.detectedLabel = detectedLabel
        self.number = number
    }
}

/// Proposes sequential track numbers for a set of files (NUM-01). Numbers are always
/// assigned sequentially in the resolved order, so a detected intro takes the first
/// number and the following chapter takes the next — the "intro shift" is handled by
/// construction rather than by trusting a spoken/written chapter number.
public enum TrackNumberPlanner {
    public static func plan(
        _ tracks: [LoadedTrack],
        options: TrackNumberOptions = TrackNumberOptions()
    ) -> [TrackNumberProposal] {
        let detected = tracks.map { ($0, marker(for: $0)) }

        let ordered: [(LoadedTrack, ChapterMarker?)] = if options.reorderByDetected {
            detected.enumerated()
                .sorted { lhs, rhs in
                    let l = lhs.element.1?.sortKey ?? (2, 0)
                    let r = rhs.element.1?.sortKey ?? (2, 0)
                    if l != r { return l < r }
                    return lhs.offset < rhs.offset // stable
                }
                .map(\.element)
        } else {
            detected
        }

        return ordered.enumerated().map { index, item in
            TrackNumberProposal(
                url: item.0.url,
                fileName: item.0.fileName,
                detectedLabel: item.1?.label,
                number: options.start + index
            )
        }
    }

    /// The string written to the track-number field for a proposal (NUM-03).
    public static func formatted(_ number: Int, total: Int, options: TrackNumberOptions) -> String {
        let padded = options.padding > 0
            ? String(format: "%0\(options.padding)d", number)
            : "\(number)"
        return options.includeTotal ? "\(padded)/\(total)" : padded
    }

    /// Detects a marker from the title tag first, then the filename stem.
    private static func marker(for track: LoadedTrack) -> ChapterMarker? {
        if let title = track.tags.first(TagKey.title),
           let fromTitle = ChapterParser.detect(in: title)
        {
            return fromTitle
        }
        return ChapterParser.detect(in: track.url.deletingPathExtension().lastPathComponent)
    }
}
