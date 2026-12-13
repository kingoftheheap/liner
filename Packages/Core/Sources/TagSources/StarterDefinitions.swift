import Foundation

/// Two ready-to-use custom source definitions (M7c, SRC-03) shipped with Liner, both keyless
/// (no `auth`) so they work with zero setup. A blank definition editor with nothing to copy is
/// close to unusable, and these are the first real evidence that the path-plus-transform
/// vocabulary covers a live API. `SourceDefinitionStore` treats their ids as read-only
/// (Ruling 5): a user can copy one as a starting point, but can't overwrite or delete the
/// shipped original.
///
/// Built via a throwing helper rather than `try!`, so a mistake in one of these hand-written
/// paths fails soft — `all` comes back empty and `starterDefinitionsValidateCleanly` in
/// `SourceDefinitionStoreTests` fails loudly — instead of crashing at process launch.
public enum StarterDefinitions {
    public static let all: [SourceDefinition] = (try? build()) ?? []

    private static func build() throws -> [SourceDefinition] {
        try [iTunesSearch(), deezer()]
    }

    /// iTunes Search API. Search (`entity=album`) returns album results directly under
    /// `results[]`. The release lookup (`entity=song`) returns a *flat* array whose first
    /// element is the album itself, followed by its tracks — there's no nested `tracks` key to
    /// point `resultsPath` at instead. `resultsFilter` (Task 6b) discards that leading element
    /// by its `wrapperType` discriminator (`"collection"` vs. `"track"`), so it never reaches
    /// the track list. The cover, `artworkUrl100`, is only a 100x100 thumbnail; a `.replace`
    /// transform rewrites it to the 600x600 size iTunes serves at the same path shape.
    private static func iTunesSearch() throws -> SourceDefinition {
        let search = try RequestSpec(
            urlTemplate: "https://itunes.apple.com/search?term={query}&entity=album",
            headers: [:],
            resultsPath: ValuePath("results[]"),
            fields: [
                "id": FieldMapping(path: ValuePath("collectionId"), transforms: []),
                "title": FieldMapping(path: ValuePath("collectionName"), transforms: []),
                "artist": FieldMapping(path: ValuePath("artistName"), transforms: []),
                "date": FieldMapping(
                    path: ValuePath("releaseDate"),
                    transforms: [.date(output: "yyyy-MM-dd")]
                ),
                "trackCount": FieldMapping(path: ValuePath("trackCount"), transforms: []),
            ]
        )
        let release = try RequestSpec(
            urlTemplate: "https://itunes.apple.com/lookup?id={id}&entity=song",
            headers: [:],
            resultsPath: ValuePath("results[]"),
            fields: [
                "title": FieldMapping(
                    path: ValuePath("results[0].collectionName"), transforms: []
                ),
                "artist": FieldMapping(
                    path: ValuePath("results[0].artistName"), transforms: []
                ),
                "date": FieldMapping(
                    path: ValuePath("results[0].releaseDate"),
                    transforms: [.date(output: "yyyy-MM-dd")]
                ),
                "track.position": FieldMapping(path: ValuePath("trackNumber"), transforms: []),
                "track.title": FieldMapping(path: ValuePath("trackName"), transforms: []),
                "track.artist": FieldMapping(path: ValuePath("artistName"), transforms: []),
                "track.disc": FieldMapping(path: ValuePath("discNumber"), transforms: []),
            ],
            resultsFilter: [FilterCondition(
                path: ValuePath("wrapperType"), op: .equals, value: "track"
            )]
        )
        return try SourceDefinition(
            id: "itunes-search",
            displayName: "iTunes Search",
            search: search,
            release: release,
            cover: .path(CoverPathSpec(
                path: ValuePath("results[0].artworkUrl100"),
                transforms: [.replace(find: "100x100bb", with: "600x600bb")]
            )),
            auth: nil,
            minRequestInterval: 1.0
        )
    }

    /// Deezer's public API. Both the album search results (`data[]`) and the per-album track
    /// listing (`tracks.data[]`) are clean, single-purpose arrays — no iTunes-style mixing of an
    /// album header into the track array — so this definition doesn't hit that limitation.
    ///
    /// It does hit a different one: confirmed live, `GET /album/{id}`'s nested `tracks.data[]`
    /// elements carry no `track_position` or `disk_number` key at all — those two keys exist
    /// only on the separate `GET /album/{id}/tracks` endpoint, which this single-request-per-
    /// lookup runtime never calls. So there's no `track.position`/`track.disc` field mapping
    /// here; track order is Deezer's response order (via `CustomTagSource`'s sequential-index
    /// fallback), and every track reports disc 1 — wrong for a genuinely multi-disc release.
    private static func deezer() throws -> SourceDefinition {
        let search = try RequestSpec(
            urlTemplate: "https://api.deezer.com/search/album?q={query}",
            headers: [:],
            resultsPath: ValuePath("data[]"),
            fields: [
                "id": FieldMapping(path: ValuePath("id"), transforms: []),
                "title": FieldMapping(path: ValuePath("title"), transforms: []),
                "artist": FieldMapping(path: ValuePath("artist.name"), transforms: []),
                "trackCount": FieldMapping(path: ValuePath("nb_tracks"), transforms: []),
            ]
        )
        let release = try RequestSpec(
            urlTemplate: "https://api.deezer.com/album/{id}",
            headers: [:],
            resultsPath: ValuePath("tracks.data[]"),
            fields: [
                "title": FieldMapping(path: ValuePath("title"), transforms: []),
                "artist": FieldMapping(path: ValuePath("artist.name"), transforms: []),
                "date": FieldMapping(path: ValuePath("release_date"), transforms: []),
                "track.title": FieldMapping(path: ValuePath("title"), transforms: []),
                "track.artist": FieldMapping(path: ValuePath("artist.name"), transforms: []),
            ]
        )
        return try SourceDefinition(
            id: "deezer",
            displayName: "Deezer",
            search: search,
            release: release,
            cover: .path(CoverPathSpec(path: ValuePath("cover_xl"))),
            auth: nil,
            minRequestInterval: 1.0
        )
    }
}
