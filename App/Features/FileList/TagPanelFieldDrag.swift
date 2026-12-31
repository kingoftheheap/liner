import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Declared in Info.plist (project.yml). Its own type, so a field dragged over a row is
    /// never confused with text dropped into a value box (#105).
    static let linerTagPanelField = UTType(exportedAs: "app.local.liner.tag-panel-field")
}

/// Moves a dragged Tag Panel field as soon as the pointer reaches another row, so the other
/// rows slide out of its way during the drag rather than after the drop (#105).
struct TagPanelFieldDropDelegate: DropDelegate {
    let key: String
    let model: LibraryModel
    let animates: Bool

    func validateDrop(info _: DropInfo) -> Bool {
        model.draggedTagPanelField != nil
    }

    func dropEntered(info _: DropInfo) {
        if animates {
            withAnimation(.snappy(duration: 0.2)) { model.tagPanelDragEntered(key) }
        } else {
            model.tagPanelDragEntered(key)
        }
    }

    func dropUpdated(info _: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info _: DropInfo) -> Bool {
        model.tagPanelDragEnded()
        return true
    }
}
