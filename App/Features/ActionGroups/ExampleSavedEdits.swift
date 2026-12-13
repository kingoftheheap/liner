import Foundation
import MetaCore

/// Built-in, read-only example saved edit for each tagging mode. Ids are fixed so a
/// selection and the tests stay stable. Examples are never persisted; duplicating one
/// makes a normal, editable saved edit.
extension TaggingMode {
    /// The example's name without the "(Example)" marker; a duplicate is named this.
    /// Localized: examples are rebuilt on every launch and never saved, so the name can
    /// follow the language.
    var exampleBaseName: String {
        switch self {
        case .audiobooks: String(localized: "Audiobook cleanup")
        case .music: String(localized: "Album cleanup")
        }
    }

    /// The name shown for the example in the Saved Edits list and menus.
    var exampleName: String {
        String(localized: "\(exampleBaseName) (Example)")
    }

    var exampleSavedEdit: ActionGroup {
        switch self {
        case .audiobooks:
            ActionGroup(
                id: UUID(uuidString: "5A1E0001-0000-4000-8000-000000000001")!,
                name: exampleName,
                actions: [
                    GroupAction(
                        id: UUID(uuidString: "5A1E0001-0000-4000-8000-0000000000A1")!,
                        .setValue(key: TagKey.genre, value: "Audiobook")
                    ),
                    GroupAction(
                        id: UUID(uuidString: "5A1E0001-0000-4000-8000-0000000000A2")!,
                        .removeField(key: TagKey.comment)
                    ),
                ]
            )
        case .music:
            ActionGroup(
                id: UUID(uuidString: "5A1E0002-0000-4000-8000-000000000002")!,
                name: exampleName,
                actions: [
                    GroupAction(
                        id: UUID(uuidString: "5A1E0002-0000-4000-8000-0000000000B1")!,
                        .changeCase(key: TagKey.title, letterCase: .title)
                    ),
                    GroupAction(
                        id: UUID(uuidString: "5A1E0002-0000-4000-8000-0000000000B2")!,
                        .removeField(key: TagKey.comment)
                    ),
                ]
            )
        }
    }
}
