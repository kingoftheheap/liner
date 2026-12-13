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
