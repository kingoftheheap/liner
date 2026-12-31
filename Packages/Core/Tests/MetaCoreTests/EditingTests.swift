import Foundation
import Testing
@testable import MetaCore

private func track(_ name: String, _ fields: [String: [String]]) -> LoadedTrack {
    LoadedTrack(url: URL(fileURLWithPath: "/music/\(name)"), tags: TrackTags(fields: fields))
}

private func url(_ name: String) -> URL {
    URL(fileURLWithPath: "/music/\(name)")
}

@Test func fieldStateReportsUniformMixedAbsent() {
    let a = track("a.mp3", ["ARTIST": ["Adele"]])
    let b = track("b.mp3", ["ARTIST": ["Adele"]])
    let c = track("c.mp3", ["ARTIST": ["Sia"]])
    let all: Set<URL> = [url("a.mp3"), url("b.mp3"), url("c.mp3")]

    var state = EditingState([a, b, c])
    #expect(state.fieldState("ARTIST", targets: [url("a.mp3"), url("b.mp3")]) == .uniform("Adele"))
    #expect(state.fieldState("ARTIST", targets: all) == .mixed)
    #expect(state.fieldState("ALBUM", targets: all) == .absent)
    _ = state // silence unused-mutability note
}

@Test func bulkSetMarksDirtyAndAggregatesUniform() {
    var state = EditingState([
        track("a.mp3", ["ARTIST": ["Adele"]]),
        track("b.mp3", ["ARTIST": ["Sia"]]),
    ])
    let all: Set<URL> = [url("a.mp3"), url("b.mp3")]
    state.setField("ARTIST", values: ["Various"], targets: all)

    #expect(state.fieldState("ARTIST", targets: all) == .uniform("Various"))
    #expect(state.dirtyCount == 2)
    #expect(state.hasUnsavedChanges)
}

@Test func clearingFieldRemovesIt() {
    var state = EditingState([track("a.mp3", ["COMMENT": ["x"], "TITLE": ["T"]])])
    state.setField("COMMENT", values: [], targets: [url("a.mp3")])
    #expect(state.fieldState("COMMENT", targets: [url("a.mp3")]) == .absent)
    #expect(state.fieldState("TITLE", targets: [url("a.mp3")]) == .uniform("T"))
}

@Test func noOpEditDoesNotDirtyOrStackUndo() {
    var state = EditingState([track("a.mp3", ["TITLE": ["Same"]])])
    state.setField("TITLE", values: ["Same"], targets: [url("a.mp3")])
    #expect(!state.hasUnsavedChanges)
    #expect(!state.canUndo)
}

@Test func undoRedoRestoresValuesAndDirtyState() {
    var state = EditingState([
        track("a.mp3", ["TITLE": ["Old A"]]),
        track("b.mp3", ["TITLE": ["Old B"]]),
    ])
    let all: Set<URL> = [url("a.mp3"), url("b.mp3")]

    state.setField("TITLE", values: ["New"], targets: all)
    #expect(state.fieldState("TITLE", targets: all) == .uniform("New"))
    #expect(state.canUndo)

    state.undo()
    // each file regained its own prior value, so the field is mixed again
    #expect(state.fieldState("TITLE", targets: all) == .mixed)
    #expect(state.fieldState("TITLE", targets: [url("a.mp3")]) == .uniform("Old A"))
    #expect(!state.hasUnsavedChanges) // back to baseline => clean
    #expect(state.canRedo)

    state.redo()
    #expect(state.fieldState("TITLE", targets: all) == .uniform("New"))
    #expect(state.hasUnsavedChanges)
}

// #14: a bulk action (many files / fields) must collapse to ONE undo step.
@Test func compoundEditUndoesAndRedoesAsOneStep() {
    var state = EditingState([
        track("a.mp3", ["TITLE": ["Old A"], "ARTIST": ["AA"]]),
        track("b.mp3", ["TITLE": ["Old B"]]),
    ])
    state.setFields([
        FieldChange(key: "TITLE", values: ["New A"], targets: [url("a.mp3")]),
        FieldChange(key: "ARTIST", values: ["Z"], targets: [url("a.mp3")]),
        FieldChange(key: "TITLE", values: ["New B"], targets: [url("b.mp3")]),
    ])
    #expect(state.fieldState("TITLE", targets: [url("a.mp3")]) == .uniform("New A"))
    #expect(state.fieldState("ARTIST", targets: [url("a.mp3")]) == .uniform("Z"))
    #expect(state.fieldState("TITLE", targets: [url("b.mp3")]) == .uniform("New B"))
    #expect(state.canUndo)

    // ONE undo reverts the entire batch...
    state.undo()
    #expect(state.fieldState("TITLE", targets: [url("a.mp3")]) == .uniform("Old A"))
    #expect(state.fieldState("ARTIST", targets: [url("a.mp3")]) == .uniform("AA"))
    #expect(state.fieldState("TITLE", targets: [url("b.mp3")]) == .uniform("Old B"))
    #expect(!state.canUndo) // exactly one frame was pushed
    #expect(!state.hasUnsavedChanges)

    // ...and ONE redo re-applies it.
    state.redo()
    #expect(state.fieldState("TITLE", targets: [url("a.mp3")]) == .uniform("New A"))
    #expect(state.fieldState("ARTIST", targets: [url("a.mp3")]) == .uniform("Z"))
    #expect(state.fieldState("TITLE", targets: [url("b.mp3")]) == .uniform("New B"))
    #expect(!state.canRedo)
}

@Test func noOpCompoundEditDoesNotStackUndo() {
    var state = EditingState([track("a.mp3", ["TITLE": ["Same"]])])
    state.setFields([FieldChange(key: "TITLE", values: ["Same"], targets: [url("a.mp3")])])
    #expect(!state.canUndo)
    #expect(!state.hasUnsavedChanges)
}

@Test func stagingCoverMarksDirtyAndFlowsThroughSave() {
    var state = EditingState([track("a.mp3", ["TITLE": ["T"]])])
    let png = Data([0x89, 0x50, 0x4E, 0x47])

    state.setCover(.set(data: png, mimeType: "image/png"), targets: [url("a.mp3")])
    #expect(state.hasUnsavedChanges)
    #expect(state.pendingCover(for: url("a.mp3")) == .set(data: png, mimeType: "image/png"))

    let pending = state.pendingSaves()
    #expect(pending.count == 1)
    #expect(pending[0].coverChange == .set(data: png, mimeType: "image/png"))

    state.markSaved(pending)
    #expect(!state.hasUnsavedChanges)
    #expect(state.pendingCover(for: url("a.mp3")) == nil)
}

@Test func markSavedClearsDirtyAgainstNewBaseline() {
    var state = EditingState([track("a.mp3", ["TITLE": ["Old"]])])
    state.setField("TITLE", values: ["New"], targets: [url("a.mp3")])
    #expect(state.pendingSaves().count == 1)

    state.markSaved(state.pendingSaves())
    #expect(!state.hasUnsavedChanges)
    #expect(state.pendingSaves().isEmpty)

    // a further edit is dirty again relative to the saved baseline
    state.setField("TITLE", values: ["Newer"], targets: [url("a.mp3")])
    #expect(state.dirtyCount == 1)
}

/// #31: an edit or cover change made while a save runs isn't in the written snapshot, so
/// marking that snapshot saved leaves it unsaved, ready for the next save.
@Test func editsMadeDuringASaveStayUnsaved() {
    let png = Data([0x89, 0x50, 0x4E, 0x47])
    var state = EditingState([track("a.mp3", ["TITLE": ["orig"]])])
    state.setField("TITLE", values: ["one"], targets: [url("a.mp3")])
    state.setCover(.set(data: png, mimeType: "image/png"), targets: [url("a.mp3")])
    let written = state.pendingSaves()

    state.setField("TITLE", values: ["two"], targets: [url("a.mp3")])
    state.setCover(.remove, targets: [url("a.mp3")])
    state.markSaved(written)

    #expect(state.hasUnsavedChanges)
    let next = state.pendingSaves()
    #expect(next.count == 1)
    #expect(next[0].baseline.all("TITLE") == ["one"])
    #expect(next[0].track.tags.all("TITLE") == ["two"])
    #expect(next[0].coverChange == .remove)
}

/// #31: the edits in a pending save, re-aimed at a renamed file, reproduce it there.
@Test func pendingSaveFieldChangesMoveToANewURL() {
    var state = EditingState([track("a.mp3", ["TITLE": ["T"], "GENRE": ["Rock"]])])
    state.setField("TITLE", values: ["New"], targets: [url("a.mp3")])
    state.setField("GENRE", values: [], targets: [url("a.mp3")])
    let changes = state.pendingSaves()[0].fieldChanges(to: url("b.mp3"))
    #expect(changes == [
        FieldChange(key: "GENRE", values: [], targets: [url("b.mp3")]),
        FieldChange(key: "TITLE", values: ["New"], targets: [url("b.mp3")]),
    ])

    var moved = EditingState([track("b.mp3", ["TITLE": ["T"], "GENRE": ["Rock"]])])
    moved.setFields(changes)
    #expect(moved.tracks[0].tags == state.tracks[0].tags)
}

/// #31: a cover staged before the save and not changed during it is cleared as saved.
@Test func coverWrittenBySaveIsCleared() {
    var state = EditingState([track("a.mp3", ["TITLE": ["T"]])])
    state.setCover(.remove, targets: [url("a.mp3")])
    let written = state.pendingSaves()
    state.setField("TITLE", values: ["U"], targets: [url("a.mp3")])
    state.markSaved(written)
    #expect(state.pendingCover(for: url("a.mp3")) == nil)
    #expect(state.dirtyCount == 1) // the title typed during the save
}

/// #50: Don't Save puts every file back to its on-disk baseline at once, drops staged
/// covers and clears undo/redo, without touching the order or the saved baseline.
@Test func discardChangesRevertsToBaseline() {
    var state = EditingState([
        track("a.mp3", ["TITLE": ["A"]]),
        track("b.mp3", ["TITLE": ["B"]]),
    ])
    state.setField("TITLE", values: ["Saved"], targets: [url("b.mp3")])
    state.markSaved(state.pendingSaves())
    state.setField("TITLE", values: ["Edited"], targets: [url("a.mp3"), url("b.mp3")])
    state.undo()
    state.setField("TITLE", values: ["Edited"], targets: [url("a.mp3")])
    state.setCover(.remove, targets: [url("b.mp3")])
    #expect(state.dirtyCount == 2)

    state.discardChanges()
    #expect(!state.hasUnsavedChanges)
    #expect(state.tracks.map { $0.tags.first("TITLE") } == ["A", "Saved"])
    #expect(state.pendingCover(for: url("b.mp3")) == nil)
    #expect(!state.canUndo && !state.canRedo)
    #expect(state.pendingSaves().isEmpty)
}

/// #34: `\\` separates values; text without it is one value, kept exactly as typed.
@Test func multiValueTextSplitsOnDoubleBackslash() {
    #expect(MultiValue.split("Alice\\\\Bob") == ["Alice", "Bob"])
    #expect(MultiValue.split("Alice \\\\ Bob \\\\ ") == ["Alice", "Bob"])
    #expect(MultiValue.split("AC/DC") == ["AC/DC"])
    #expect(MultiValue.split(" Spaced; Name ") == [" Spaced; Name "])
    #expect(MultiValue.split("") == [])
    #expect(MultiValue.join(["Alice", "Bob"]) == "Alice\\\\Bob")
    #expect(MultiValue.split(MultiValue.join(["A", "B", "C"])) == ["A", "B", "C"])
}

/// #34: lists that differ after the first value read as mixed; equal lists as one value.
@Test func fieldStateComparesWholeLists() {
    let state = EditingState([
        track("a.mp3", ["ARTIST": ["Alice", "Bob"]]),
        track("b.mp3", ["ARTIST": ["Alice", "Carol"]]),
        track("c.mp3", ["ARTIST": ["Alice", "Bob"]]),
    ])
    #expect(state.fieldState("ARTIST", targets: [url("a.mp3"), url("b.mp3")]) == .mixed)
    #expect(state
        .fieldState("ARTIST", targets: [url("a.mp3"), url("c.mp3")]) == .uniform("Alice\\\\Bob"))
}

/// #99: TagLib upper-cases only a–z in a field name, so a TXXX "Erzähler" reads as
/// "ERZäHLER". Looking it up or setting it by any spelling must use that same key.
@Test func nonASCIIFieldNamesMatchTagLibsKey() {
    var tags = TrackTags(fields: ["ERZäHLER": ["One"]])
    #expect(tags.first("Erzähler") == "One")
    tags.setValues(["Two"], forKey: "Erzähler")
    #expect(tags.fields == ["ERZäHLER": ["Two"]])
    #expect(TagKey.normalized("erzähler ñ") == "ERZäHLER ñ")
}
