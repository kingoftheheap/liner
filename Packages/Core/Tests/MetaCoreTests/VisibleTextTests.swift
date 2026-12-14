import Foundation
import Testing
@testable import MetaCore

// #52: invisible characters in tag values are shown as symbols in one-line boxes, and the
// symbols turn back into the characters, so an unedited value is saved unchanged.

@Test func invisibleCharactersAreShownAsSymbols() {
    #expect(VisibleText.shown("Line one\nLine two\tTab\u{202E}3pm")
        == "Line one⏎Line two⇥Tab⟨RLO⟩3pm")
    #expect(VisibleText.shown("a\r\nb\rc\u{2028}d") == "a⏎b⏎c⏎d") // each line break once
    #expect(VisibleText.shown("bell\u{07}del\u{7F}") == "bell␇del␡")
    #expect(VisibleText.shown("\u{200E}x\u{2066}y\u{2069}") == "⟨LRM⟩x⟨LRI⟩y⟨PDI⟩")
    #expect(VisibleText.shown("Ünïcödé 日本 🎸 עברית") == "Ünïcödé 日本 🎸 עברית") // untouched
}

@Test func symbolsTurnBackIntoCharacters() {
    for value in ["Line one\nLine two\tTab\u{202E}3pm", "bell\u{07}del\u{7F}",
                  "\u{200E}x\u{2066}y\u{2069}", "plain", ""]
    {
        #expect(VisibleText.stored(VisibleText.shown(value)) == value)
    }
    #expect(VisibleText.stored("a⏎b") == "a\nb") // typed by the user the same way
    #expect(VisibleText.stored("a\r\nb".map(String.init).joined()) == "a\r\nb") // no symbols
    // Brackets that aren't a mark's name stay as typed.
    #expect(VisibleText.stored("⟨abc⟩ ⟨RLO ⟨") == "⟨abc⟩ ⟨RLO ⟨")
}

@Test func displayShowsSymbolsAcrossSeveralValues() {
    let track = LoadedTrack(url: URL(fileURLWithPath: "/m/a.mp3"),
                            tags: TrackTags(fields: ["COMMENT": ["one\ntwo", "three"]]))
    #expect(track.display("COMMENT") == "one⏎two\\\\three")
}
