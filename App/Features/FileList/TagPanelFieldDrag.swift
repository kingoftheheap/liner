import CoreTransferable
import UniformTypeIdentifiers

extension UTType {
    /// Declared in Info.plist (project.yml). Its own type, so a field dropped on a row is
    /// never confused with text dropped into a value box (#105).
    static let linerTagPanelField = UTType(exportedAs: "app.local.liner.tag-panel-field")
}

/// A Tag Panel field being dragged to a new place in the panel (#105).
struct TagPanelFieldDrag: Codable, Transferable {
    let key: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .linerTagPanelField)
    }
}
