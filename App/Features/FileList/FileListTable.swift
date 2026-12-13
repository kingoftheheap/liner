import AppKit
import MetaCore
import SwiftUI

/// AppKit `NSTableView` wrapped for SwiftUI. AppKit is used here (rather than a
/// SwiftUI `Table`) because the file list is dense, inline-editable in M3, and
/// supports custom/reorderable columns — areas where `NSTableView` is the reliable
/// choice (build-framework §4). Sorting, multi-selection (LIB-04), and native
/// column reordering (CST-01) are wired back to `LibraryModel`.
struct FileListTable: NSViewRepresentable {
    let model: LibraryModel

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView()
        table.allowsMultipleSelection = true
        table.setAccessibilityLabel(String(localized: "Files"))
        table.allowsColumnReordering = true
        table.allowsColumnResizing = true
        table.usesAlternatingRowBackgroundColors = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.style = .inset
        table.dataSource = context.coordinator
        table.delegate = context.coordinator

        let coordinator = context.coordinator
        coordinator.table = table
        coordinator.rebuildColumns(model.columns)
        let menu = NSMenu()
        menu.autoenablesItems = false // Paste Tags sets isEnabled itself
        menu.delegate = coordinator
        table.menu = menu

        NotificationCenter.default.addObserver(
            coordinator,
            selector: #selector(Coordinator.columnsDidMove(_:)),
            name: NSTableView.columnDidMoveNotification,
            object: table
        )
        NotificationCenter.default.addObserver(
            coordinator,
            selector: #selector(Coordinator.columnDidResize(_:)),
            name: NSTableView.columnDidResizeNotification,
            object: table
        )

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? NSTableView else { return }
        let coordinator = context.coordinator
        coordinator.model = model

        if coordinator.columnIDs != model.columns.map(\.id) {
            let added = model.columns.lastIndex { !coordinator.columnIDs.contains($0.id) }
            coordinator.rebuildColumns(model.columns)
            // A column just turned on is added at the right end, often off-screen.
            if let added {
                table.scrollColumnToVisible(added)
            }
        }
        // A reload would cancel an inline edit in progress (each keystroke updates
        // the model's pending edit, which re-renders this view). Keep the old rows so
        // keystrokes still map to the file being edited; refresh after it ends.
        if table.editedRow < 0 {
            coordinator.tracks = model.visibleTracks
            table.reloadData()
        }
        coordinator.syncSelection()
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate,
        NSTextFieldDelegate, NSMenuDelegate
    {
        var model: LibraryModel
        weak var table: NSTableView?
        var tracks: [LoadedTrack]
        var columnIDs: [String] = []
        private var isSyncingSelection = false

        init(model: LibraryModel) {
            self.model = model
            tracks = model.visibleTracks
        }

        func rebuildColumns(_ specs: [ColumnSpec]) {
            guard let table else { return }
            for column in table.tableColumns {
                table.removeTableColumn(column)
            }
            for spec in specs {
                let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(spec.id))
                column.title = spec.displayTitle
                column.width = spec.width
                column.minWidth = 48
                if spec.isNumeric {
                    column.headerCell.alignment = .right
                }
                column.sortDescriptorPrototype = NSSortDescriptor(key: spec.id, ascending: true)
                table.addTableColumn(column)
            }
            columnIDs = specs.map(\.id)
            table.reloadData()
        }

        // MARK: Data source

        func numberOfRows(in _: NSTableView) -> Int {
            tracks.count
        }

        func tableView(
            _ tableView: NSTableView,
            viewFor tableColumn: NSTableColumn?,
            row: Int
        ) -> NSView? {
            guard let tableColumn, row < tracks.count else { return nil }
            let id = tableColumn.identifier
            let cell: NSTableCellView
            if let reused = tableView
                .makeView(withIdentifier: id, owner: self) as? NSTableCellView
            {
                cell = reused
            } else {
                cell = NSTableCellView()
                let spec = model.columns.first { $0.id == id.rawValue }
                let editable = spec?.kind == .tag
                let numeric = spec?.isNumeric == true
                // Clicking a tag cell to edit it selects the whole value.
                let field: NSTextField = editable ? SelectAllOnClickTextField() : NSTextField()
                field.isBordered = false
                field.drawsBackground = false
                field.lineBreakMode = .byTruncatingTail
                field.translatesAutoresizingMaskIntoConstraints = false
                // Numbers line up: right-aligned, monospaced digits (NFR-04).
                field.font = numeric
                    ? .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
                    : .systemFont(ofSize: NSFont.systemFontSize)
                field.alignment = numeric ? .right : .natural
                field.isEditable = editable // inline editing for tag columns (EDIT-03)
                field.isSelectable = editable
                if editable {
                    field.delegate = self
                    field.target = self
                    field.action = #selector(cellEdited(_:))
                    field.cell?.sendsActionOnEndEditing = true
                }
                cell.addSubview(field)
                cell.textField = field
                NSLayoutConstraint.activate([
                    field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                    field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                    field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                ])
                cell.identifier = id
            }
            if let spec = model.columns.first(where: { $0.id == id.rawValue }) {
                let track = tracks[row]
                var string = spec.value(for: track)
                if spec.kind == .fileName,
                   track.isDirty
                {
                    string = "• " + string // unsaved (LIB-05)
                }
                cell.textField?.stringValue = string
                if spec.kind == .fileName {
                    // Cells are reused: always set or clear, never leave stale.
                    cell.textField?.setAccessibilityValue(nil)
                    cell.textField?.setAccessibilityLabel(
                        track.isDirty
                            ? String(localized: "Filename, Unsaved changes")
                            : String(localized: "Filename")
                    )
                }
            } else {
                cell.textField?.setAccessibilityValue(nil)
                cell.textField?.setAccessibilityLabel(nil)
            }
            return cell
        }

        // MARK: Delegate — sorting, selection, reordering

        func tableView(
            _ tableView: NSTableView,
            sortDescriptorsDidChange _: [NSSortDescriptor]
        ) {
            guard let descriptor = tableView.sortDescriptors.first, let key = descriptor.key
            else { return }
            model.sort(byColumnID: key, ascending: descriptor.ascending)
        }

        func tableViewSelectionDidChange(_: Notification) {
            guard !isSyncingSelection, let table else { return }
            model.selection = Set(table.selectedRowIndexes.compactMap { row in
                row < tracks.count ? tracks[row].url : nil
            })
        }

        func syncSelection() {
            guard let table else { return }
            let desired = IndexSet(tracks.indices
                .filter { model.selection.contains(tracks[$0].url) })
            guard desired != table.selectedRowIndexes else { return }
            isSyncingSelection = true
            table.selectRowIndexes(desired, byExtendingSelection: false)
            isSyncingSelection = false
        }

        @objc func columnsDidMove(_: Notification) {
            guard let table else { return }
            model.reorderColumns(to: table.tableColumns.map(\.identifier.rawValue))
        }

        private var pendingWidths: Task<Void, Never>?

        /// Saves column widths once the user's drag of a column edge pauses (#91). Widths
        /// that change because the window resized aren't saved.
        @objc func columnDidResize(_: Notification) {
            guard let header = table?.headerView, header.resizedColumn >= 0 else { return }
            pendingWidths?.cancel()
            pendingWidths = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled, let self, let table else { return }
                model.setColumnWidths(Dictionary(uniqueKeysWithValues: table.tableColumns
                        .map { ($0.identifier.rawValue, Double($0.width)) }))
            }
        }

        /// Commits an inline cell edit to the single file in that row (EDIT-03).
        @objc func cellEdited(_ sender: NSTextField) {
            if let edit = model.pendingFieldEdit,
               edit.value == sender.stringValue,
               let key = key(for: sender),
               edit.key == key,
               let row = table?.row(for: sender), row >= 0, row < tracks.count,
               edit.targets == [tracks[row].url]
            {
                model.commitPendingFieldEdit()
            } else if let key = key(for: sender) {
                model.discardPendingFieldEdit(for: key)
            }
            refreshAfterEditing()
        }

        /// Refreshes anything a skipped update left stale while the cell was editing
        /// (on Return, and on Esc so the row shows the stored value again). Runs in the
        /// default run-loop mode only: when a click on another row ends the edit, the table
        /// is still tracking that click, and a reload then would drop the new row's selection
        /// and put back the old one.
        private func refreshAfterEditing() {
            RunLoop.main.perform(inModes: [.default]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, let table = self.table, table.editedRow < 0 else { return }
                    self.tracks = self.model.visibleTracks
                    table.reloadData()
                    self.syncSelection()
                }
            }
        }

        private func key(for field: NSTextField) -> String? {
            guard let table else { return nil }
            let column = table.column(for: field)
            guard column >= 0, column < model.columns.count,
                  model.columns[column].kind == .tag else { return nil }
            return model.columns[column].id
        }

        // MARK: Context menu (#69)

        /// Built on each right-click. A click on a row outside the selection selects that
        /// row first, as in Finder. An empty menu is not shown.
        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let table else { return }
            let row = table.clickedRow
            if row >= 0, !table.selectedRowIndexes.contains(row) {
                table.selectRowIndexes([row], byExtendingSelection: false)
            }
            guard model.canEditSelection else { return }
            menu.addItem(menuItem(String(localized: "Rename Files…"), #selector(renameSelection)))
            if model.restoreTarget != nil {
                menu.addItem(menuItem(
                    String(localized: "Restore from Backup…"),
                    #selector(restoreBackup)
                ))
            }
            menu.addItem(.separator())
            menu.addItem(menuItem(String(localized: "Copy Tags"), #selector(copyTags)))
            let paste = menuItem(String(localized: "Paste Tags"), #selector(pasteTags))
            paste.isEnabled = model.copiedTags != nil
            menu.addItem(paste)
            menu.addItem(.separator())
            menu.addItem(menuItem(String(localized: "Paste Cover"), #selector(pasteCover)))
            menu.addItem(menuItem(String(localized: "Remove Cover…"), #selector(removeCover)))
            menu.addItem(menuItem(String(localized: "Remove Tags…"), #selector(removeTags)))
        }

        private func menuItem(_ title: String, _ action: Selector) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            return item
        }

        @objc private func renameSelection() {
            model.present(.rename)
        }

        @objc private func restoreBackup() {
            model.present(.restoreBackup)
        }

        @objc private func pasteCover() {
            if !model.pasteCover() {
                NSSound.beep()
            }
        }

        @objc private func copyTags() {
            model.copyTags()
        }

        @objc private func pasteTags() {
            model.pasteTags()
        }

        @objc private func removeCover() {
            model.confirmingRemoveCover = true
        }

        @objc private func removeTags() {
            model.confirmingRemoveTags = true
        }

        /// Esc cancels the cell edit, so the text typed so far must not stay pending.
        func control(
            _ control: NSControl,
            textView _: NSTextView,
            doCommandBy selector: Selector
        ) -> Bool {
            if selector == #selector(NSResponder.cancelOperation(_:)),
               let field = control as? NSTextField, let key = key(for: field)
            {
                model.discardPendingFieldEdit(for: key)
                refreshAfterEditing()
            }
            return false
        }

        /// Records the in-progress inline edit so Save can commit it before Return.
        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField, let table else { return }
            let row = table.row(for: field)
            let column = table.column(for: field)
            guard row >= 0, row < tracks.count, column >= 0,
                  column < model.columns.count else { return }
            let spec = model.columns[column]
            guard spec.kind == .tag else { return }
            model.notePendingFieldEdit(
                spec.id,
                value: field.stringValue,
                targets: [tracks[row].url]
            )
        }
    }
}
