import Testing
@testable import MetaCore

@Test func sanitizeReplacesIllegalCharacters() {
    #expect(sanitizeFilename("AC/DC: Back?") == "AC_DC_ Back_")
}

@Test func sanitizeTrimsSurroundingWhitespace() {
    #expect(sanitizeFilename("  Song Title  ") == "Song Title")
}

@Test func sanitizeLeavesCleanNamesUntouched() {
    #expect(sanitizeFilename("01 - Intro") == "01 - Intro")
}

@Test func versionMarkerIsPresent() {
    #expect(MetaCore.version.hasPrefix("0."))
}

/// #43: line breaks and tabs from tag values become spaces; other control characters and
/// text-direction marks are removed, so a name can't hide its real ending.
@Test func sanitizeKeepsControlAndDirectionCharactersOut() {
    #expect(sanitizeFilename("Line one\nLine two\tTab") == "Line one Line two Tab")
    #expect(sanitizeFilename("song\u{202E}3pm.exe") == "song3pm.exe")
    #expect(sanitizeFilename("a\u{0007}b\u{2067}c\u{200F}d") == "abcd")
    #expect(sanitizeFilename("Ünïcödé 日本 🎸") == "Ünïcödé 日本 🎸") // ordinary text untouched
}

@Test func renderedRenameDropsControlCharacters() {
    let tags = TrackTags(fields: ["TITLE": ["Line one\nLine two\tTab\u{202E}3pm.exe"]])
    #expect(RenamePattern("%title%").render(tags: tags) == "Line one Line two Tab3pm.exe")
}
