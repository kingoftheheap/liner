import Foundation

/// Decoders for the Audible catalog search and Audnexus book/chapter
/// responses. Every field except the ASIN is optional so a sparse record
/// never fails the whole decode.
enum AudibleResponse {
    struct Person: Decodable {
        let name: String?
    }

    struct SearchProduct: Decodable {
        let asin: String?
        let title: String?
        let subtitle: String?
        let authors: [Person]?
        let releaseDate: String?

        enum CodingKeys: String, CodingKey {
            case asin, title, subtitle, authors
            case releaseDate = "release_date"
        }
    }

    struct SearchEnvelope: Decodable {
        let products: [SearchProduct]?
    }

    struct Book: Decodable {
        let asin: String
        let title: String?
        let subtitle: String?
        let authors: [Person]?
        let narrators: [Person]?
        let releaseDate: String?
        let image: String?
    }

    struct Chapter: Decodable {
        let title: String?
        let lengthMs: Int?
    }

    /// Decodes one element, or records `nil` when it is malformed, so one bad
    /// chapter does not discard the rest of the list.
    struct LossyChapter: Decodable {
        let chapter: Chapter?

        init(from decoder: Decoder) throws {
            chapter = try? Chapter(from: decoder)
        }
    }

    struct ChapterEnvelope: Decodable {
        let chapters: [LossyChapter]?
        let brandIntroDurationMs: Int?
        let brandOutroDurationMs: Int?
    }

    private static func names(_ people: [Person]?) -> [String] {
        var seen = Set<String>()
        return (people ?? []).compactMap { $0.name?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// "Title: Subtitle", both trimmed. The subtitle is appended only when it is
    /// non-empty and not already part of the title (case-insensitive).
    static func fullTitle(title: String?, subtitle: String?) -> String {
        let main = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let sub = (subtitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sub.isEmpty else { return main }
        guard !main.isEmpty else { return sub }
        if main.range(of: sub, options: .caseInsensitive) != nil { return main }
        return main + ": " + sub
    }

    /// The cover is used only when it is a non-empty `https` URL.
    static func coverURL(_ image: String?) -> URL? {
        guard let image = image?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: image), url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false
        else { return nil }
        return url
    }

    /// Longest plausible single chapter (100 hours). Anything else from the
    /// untrusted API is dropped so the matcher never sees a bad length.
    static let maxChapterMs = 360_000_000

    static func validChapterLength(_ ms: Int?) -> Int? {
        guard let ms, ms > 0, ms <= maxChapterMs else { return nil }
        return ms
    }

    /// Audible ASINs are short alphanumeric ids; anything else could change
    /// the URL path or query when interpolated.
    static func isValidASIN(_ id: String) -> Bool {
        let scalars = id.unicodeScalars
        return (1 ... 20).contains(scalars.count) && scalars.allSatisfy {
            ($0.value < 128) && (CharacterSet.alphanumerics.contains($0))
        }
    }

    static func searchResults(from data: Data) throws -> [SourceSearchResult] {
        guard let envelope = try? JSONDecoder().decode(SearchEnvelope.self, from: data) else {
            throw SourceError.decode
        }
        return (envelope.products ?? []).compactMap { product in
            guard let asin = product.asin, isValidASIN(asin) else { return nil }
            return SourceSearchResult(
                id: asin,
                title: fullTitle(title: product.title, subtitle: product.subtitle),
                artist: names(product.authors).joined(separator: ", "),
                date: product.releaseDate,
                trackCount: nil
            )
        }
    }

    static func book(from data: Data) throws -> Book {
        guard let book = try? JSONDecoder().decode(Book.self, from: data) else {
            throw SourceError.decode
        }
        return book
    }

    static func release(book: Book, chaptersData: Data?) throws -> SourceRelease {
        var tracks: [SourceTrack] = []
        var trim: DurationTrim?
        if let chaptersData {
            // An undecodable 200 body is an error, not "no chapters"; a valid body
            // without a `chapters` array is zero tracks.
            guard let envelope = try? JSONDecoder().decode(ChapterEnvelope.self, from: chaptersData) else {
                throw SourceError.decode
            }
            let chapters = (envelope.chapters ?? []).compactMap(\.chapter)
            tracks = chapters.enumerated().map { index, chapter in
                SourceTrack(
                    position: index + 1,
                    title: chapter.title ?? "",
                    artist: nil,
                    discNumber: 1,
                    durationMs: validChapterLength(chapter.lengthMs)
                )
            }
            // Untrusted: out-of-range values would overflow the matcher's arithmetic.
            if let intro = envelope.brandIntroDurationMs, let outro = envelope.brandOutroDurationMs,
               (0 ... maxChapterMs).contains(intro), (0 ... maxChapterMs).contains(outro)
            {
                trim = DurationTrim(introMs: intro, outroMs: outro)
            }
        }
        // Album is the full title ("Title: Subtitle"), matching the search results list.
        let title = fullTitle(title: book.title, subtitle: book.subtitle)
        return SourceRelease(
            id: book.asin,
            title: title,
            artist: names(book.authors).joined(separator: ", "),
            date: book.releaseDate,
            tracks: tracks,
            coverArtAvailable: coverURL(book.image) != nil,
            narrators: names(book.narrators),
            isAudiobook: true,
            durationTrim: trim
        )
    }
}
