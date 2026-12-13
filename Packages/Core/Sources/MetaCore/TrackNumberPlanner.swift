import Foundation

/// How Number Tracks sets the Disc field (NUM-02).
public enum DiscMode: String, Sendable, Equatable, CaseIterable {
    /// Leave Disc alone.
    case keep
    /// One disc number for every file.
    case same
    /// Each folder is a disc, numbered 1, 2, 3… in the order its first file appears.
    /// Track numbers restart on each disc.
    case perFolder
}

/// Numbering options (NUM-02, NUM-03).
public struct TrackNumberOptions: Sendable, Equatable {
    public var start: Int
    /// Zero-pad width; 0 means no padding.
    public var padding: Int
    /// Write `n/total` instead of just `n`.
    public var includeTotal: Bool
    /// The total in `n/total`; nil means the number of files (on each disc, when
    /// numbering per folder).
    public var trackTotal: Int?
    /// Reorder by detected chapter markers (front matter first, numbered ascending,
    /// back matter last) before numbering. Off keeps the list's current order. When
    /// numbering per folder, files are reordered within each disc.
    public var reorderByDetected: Bool
    public var discMode: DiscMode
    /// The disc number for `.same`.
    public var disc: Int
    /// Write the disc as `n/total`.
    public var includeDiscTotal: Bool
    /// The total in the disc's `n/total`; nil means the number of folders for
    /// `.perFolder`, and no total for `.same`.
    public var discTotal: Int?

    public init(
        start: Int = 1,
        padding: Int = 2,
        includeTotal: Bool = false,
        trackTotal: Int? = nil,
        reorderByDetected: Bool = false,
        discMode: DiscMode = .keep,
        disc: Int = 1,
        includeDiscTotal: Bool = false,
        discTotal: Int? = nil
    ) {
        self.start = start
        self.padding = padding
        self.includeTotal = includeTotal
        self.trackTotal = trackTotal
        self.reorderByDetected = reorderByDetected
        self.discMode = discMode
        self.disc = disc
        self.includeDiscTotal = includeDiscTotal
        self.discTotal = discTotal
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
    /// The track total for this file: the typed total, else the file count of its disc.
    public var trackTotal: Int
    /// The disc number to write, or nil to leave Disc alone.
    public var disc: Int?
    /// The disc total to write in `n/total`, or nil for none.
    public var discTotal: Int?

    public init(
        url: URL,
        fileName: String,
        detectedLabel: String?,
        number: Int,
        trackTotal: Int,
        disc: Int? = nil,
        discTotal: Int? = nil
    ) {
        self.url = url
        self.fileName = fileName
        self.detectedLabel = detectedLabel
        self.number = number
        self.trackTotal = trackTotal
        self.disc = disc
        self.discTotal = discTotal
    }
}

/// Proposes sequential track numbers for a set of files (NUM-01). Numbers are always
/// assigned sequentially in the resolved order, so a detected intro takes the first
/// number and the following chapter takes the next — the "intro shift" is handled by
/// construction rather than by trusting a spoken/written chapter number. Numbering per
/// folder (NUM-02) does this on each disc, starting again at `start`.
public enum TrackNumberPlanner {
    public static func plan(
        _ tracks: [LoadedTrack],
        options: TrackNumberOptions = TrackNumberOptions()
    ) -> [TrackNumberProposal] {
        let discs: [[LoadedTrack]] = options.discMode == .perFolder
            ? groupedByFolder(tracks)
            : [tracks]
        // A typed total of 0 or less counts as not typed.
        let typedTrackTotal = options.trackTotal.flatMap { $0 > 0 ? $0 : nil }
        let typedDiscTotal = options.discTotal.flatMap { $0 > 0 ? $0 : nil }
        let discTotal: Int? = switch options.discMode {
        case .keep: nil
        case .same: options.includeDiscTotal ? typedDiscTotal : nil
        case .perFolder: options.includeDiscTotal ? (typedDiscTotal ?? discs.count) : nil
        }

        return discs.enumerated().flatMap { discIndex, discTracks in
            let disc: Int? = switch options.discMode {
            case .keep: nil
            case .same: options.disc
            case .perFolder: discIndex + 1
            }
            let trackTotal = typedTrackTotal ?? discTracks.count
            return ordered(discTracks, options: options).enumerated().map { index, item in
                TrackNumberProposal(
                    url: item.0.url,
                    fileName: item.0.fileName,
                    detectedLabel: item.1?.label,
                    number: options.start + index,
                    trackTotal: trackTotal,
                    disc: disc,
                    discTotal: discTotal
                )
            }
        }
    }

    /// The string written to the Track field for a proposal (NUM-03).
    public static func trackText(_ proposal: TrackNumberProposal,
                                 options: TrackNumberOptions) -> String
    {
        formatted(proposal.number, total: proposal.trackTotal, options: options)
    }

    /// The string written to the Disc field (NUM-02), or nil to leave Disc alone. Disc
    /// numbers are not zero-padded.
    public static func discText(_ proposal: TrackNumberProposal) -> String? {
        guard let disc = proposal.disc else { return nil }
        guard let total = proposal.discTotal else { return "\(disc)" }
        return "\(disc)/\(total)"
    }

    /// `number` zero-padded to `options.padding`, with `/total` when `includeTotal` is on.
    public static func formatted(_ number: Int, total: Int, options: TrackNumberOptions) -> String {
        let padded = options.padding > 0
            ? String(format: "%0\(options.padding)d", number)
            : "\(number)"
        return options.includeTotal ? "\(padded)/\(total)" : padded
    }

    /// The files grouped by folder, folders in the order their first file appears and files
    /// in list order within each.
    private static func groupedByFolder(_ tracks: [LoadedTrack]) -> [[LoadedTrack]] {
        var order: [URL] = []
        var groups: [URL: [LoadedTrack]] = [:]
        for track in tracks {
            let folder = track.url.deletingLastPathComponent().standardizedFileURL
            if groups[folder] == nil { order.append(folder) }
            groups[folder, default: []].append(track)
        }
        return order.compactMap { groups[$0] }
    }

    /// The files with their detected markers, reordered by marker when that option is on.
    private static func ordered(
        _ tracks: [LoadedTrack],
        options: TrackNumberOptions
    ) -> [(LoadedTrack, ChapterMarker?)] {
        let detected = tracks.map { ($0, marker(for: $0)) }
        guard options.reorderByDetected else { return detected }
        return detected.enumerated()
            .sorted { lhs, rhs in
                let l = lhs.element.1?.sortKey ?? (2, 0)
                let r = rhs.element.1?.sortKey ?? (2, 0)
                if l != r { return l < r }
                return lhs.offset < rhs.offset // stable
            }
            .map(\.element)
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
