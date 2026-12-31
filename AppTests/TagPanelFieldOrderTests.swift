import Foundation
import MetaCore
import Testing
@testable import Liner

// #105: the Tag Panel's fields can be moved up and down (right-click ▸ Move Up / Move Down),
// for example Disc above Track for a multi-disc album, and the order survives a relaunch.

/// A model with its own settings (one fixed suite, emptied first), so a test never reads
/// or writes the user's Tag Panel fields and leaves no settings file behind (#115). These
/// tests never save, so no backup folder is needed.
@MainActor private func freshModel(_ defaults: UserDefaults) -> LibraryModel {
    let model = LibraryModel()
    model.sourceDefaults = defaults
    return model
}

@MainActor private func fieldOrderModel() throws -> (LibraryModel, UserDefaults) {
    let suite = "liner.tests.fieldorder"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defaults.removePersistentDomain(forName: suite)
    return (freshModel(defaults), defaults)
}

@MainActor private func position(_ key: String, in model: LibraryModel) -> Int? {
    model.tagPanelFieldKeys.firstIndex(of: key)
}

@MainActor @Test func discCanMoveAboveTrackAndStaysThereAfterRelaunch() throws {
    let (model, defaults) = try fieldOrderModel()
    defer { defaults.removePersistentDomain(forName: "liner.tests.fieldorder") }
    let track = try #require(position(TagKey.track, in: model))
    #expect(position(TagKey.disc, in: model) == track + 1)

    model.moveTagPanelField(TagKey.disc, .up)
    #expect(position(TagKey.disc, in: model) == track)
    #expect(position(TagKey.track, in: model) == track + 1)

    let reopened = freshModel(defaults)
    #expect(reopened.tagPanelFieldKeys == model.tagPanelFieldKeys)
}

@MainActor @Test func movingAFieldSkipsHiddenOnesAndKeepsTheirPlace() throws {
    let (model, defaults) = try fieldOrderModel()
    defer { defaults.removePersistentDomain(forName: "liner.tests.fieldorder") }
    // Title, Artist, Album, Album Artist, Year, Track, …
    model.setTagPanelField(TagKey.date, shown: false)
    model.moveTagPanelField(TagKey.track, .up)
    let shown = model.tagPanelFieldKeys
    #expect(Array(shown.prefix(5))
        == [TagKey.title, TagKey.artist, TagKey.album, TagKey.track, TagKey.albumArtist])

    // Shown again, Year comes back after Album Artist, where it was.
    model.setTagPanelField(TagKey.date, shown: true)
    #expect(Array(model.tagPanelFieldKeys.prefix(6)) == [
        TagKey.title, TagKey.artist, TagKey.album, TagKey.track, TagKey.albumArtist,
        TagKey.date,
    ])
}

@MainActor @Test func theEndFieldsCannotMovePastTheEnds() throws {
    let (model, defaults) = try fieldOrderModel()
    defer { defaults.removePersistentDomain(forName: "liner.tests.fieldorder") }
    let before = model.tagPanelFieldKeys
    let first = try #require(before.first)
    let last = try #require(before.last)

    #expect(!model.canMoveTagPanelField(first, .up))
    #expect(model.canMoveTagPanelField(first, .down))
    #expect(!model.canMoveTagPanelField(last, .down))
    #expect(model.canMoveTagPanelField(last, .up))
    model.moveTagPanelField(first, .up)
    model.moveTagPanelField(last, .down)
    #expect(model.tagPanelFieldKeys == before)
}

@MainActor @Test func addedFieldsGoToTheEndOfAReorderedPanel() throws {
    let (model, defaults) = try fieldOrderModel()
    defer { defaults.removePersistentDomain(forName: "liner.tests.fieldorder") }
    model.addCustomField("narrator")
    model.moveTagPanelField("NARRATOR", .up)
    model.moveTagPanelField(TagKey.disc, .up)
    model.addCustomField("mood")
    #expect(model.tagPanelFieldKeys.last == "MOOD")

    // A removed field added again also goes to the end, not back to its old place.
    model.setTagPanelField("NARRATOR", shown: false)
    model.addCustomField("narrator")
    #expect(model.tagPanelFieldKeys.last == "NARRATOR")
}

/// Dragging a field's name onto another field puts it in that field's place: above it when
/// moving up, below it when moving down, as in a Finder list.
@MainActor @Test func draggingAFieldOntoAnotherTakesItsPlace() throws {
    let (model, defaults) = try fieldOrderModel()
    defer { defaults.removePersistentDomain(forName: "liner.tests.fieldorder") }

    model.moveTagPanelField(TagKey.disc, onto: TagKey.track)
    let track = try #require(position(TagKey.track, in: model))
    #expect(position(TagKey.disc, in: model) == track - 1)

    model.moveTagPanelField(TagKey.title, onto: TagKey.album)
    #expect(Array(model.tagPanelFieldKeys.prefix(3))
        == [TagKey.artist, TagKey.album, TagKey.title])

    let before = model.tagPanelFieldKeys
    model.moveTagPanelField(TagKey.genre, onto: TagKey.genre)
    model.moveTagPanelField("NOT-IN-PANEL", onto: TagKey.genre)
    model.moveTagPanelField(TagKey.genre, onto: "NOT-IN-PANEL")
    #expect(model.tagPanelFieldKeys == before)
}

/// Live reordering: while a field is dragged, each field the pointer reaches makes room at
/// once, so the rows move with the drag instead of after the drop.
@MainActor @Test func aDraggedFieldMovesAsThePointerReachesEachField() throws {
    let (model, defaults) = try fieldOrderModel()
    defer { defaults.removePersistentDomain(forName: "liner.tests.fieldorder") }

    model.tagPanelDragStarted(TagKey.genre)
    model.tagPanelDragEntered(TagKey.disc)
    let disc = try #require(position(TagKey.disc, in: model))
    #expect(position(TagKey.genre, in: model) == disc - 1)
    model.tagPanelDragEntered(TagKey.track)
    let track = try #require(position(TagKey.track, in: model))
    #expect(position(TagKey.genre, in: model) == track - 1)

    // The pointer over the dragged field itself, or no drag going on, changes nothing.
    let before = model.tagPanelFieldKeys
    model.tagPanelDragEntered(TagKey.genre)
    model.tagPanelDragEnded()
    model.tagPanelDragEntered(TagKey.title)
    #expect(model.tagPanelFieldKeys == before)
}
