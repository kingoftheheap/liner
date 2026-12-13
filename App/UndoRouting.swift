/// Where Undo/Redo go, given which kind of window is key (M8).
///
/// - Library window: the field editor takes Undo only while an inline edit is pending;
///   otherwise the model undoes the last tag change.
/// - Tool panel (Quick Actions, Number Tracks, Saved Edits): a text field being edited takes
///   Undo; otherwise the model does, so ⌘Z right after Apply undoes the Apply.
///   With a sheet open, a load running or a Saved Edits run, the model does not undo.
/// - Any other window (Settings, Custom Sources, a sheet): only a text field can take Undo.
///   Tags never change from Undo there.
enum UndoRouting {
    enum KeyWindow { case library, toolPanel, other, none }
    enum Route { case fieldEditor, model, none }

    static func route(keyWindow: KeyWindow, fieldEditorActive: Bool,
                      pendingFieldEdit: Bool, toolActionsBlocked: Bool = false) -> Route
    {
        switch keyWindow {
        case .library: fieldEditorActive && pendingFieldEdit ? .fieldEditor : .model
        case .toolPanel:
            if fieldEditorActive {
                .fieldEditor
            } else {
                toolActionsBlocked ? .none : .model
            }
        case .other: fieldEditorActive ? .fieldEditor : .none
        case .none: .none
        }
    }
}
