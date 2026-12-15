import SwiftUI
import AppKit
import FinderBreckCore

/// Native row selection, inline tag dots, rich context menu, and one pasteboard writer per dragged file.
struct NativeFileList: NSViewRepresentable {
    let items: [BrowserItem]
    let grouped: Bool
    let foldersFirst: Bool
    var rowHeight: CGFloat = 24
    var visibleColumns: [ListColumnID] = ListColumnID.defaults
    var onToggleColumn: ((ListColumnID) -> Void)? = nil
    var onResetColumns: (() -> Void)? = nil
    @Binding var selection: Set<URL>
    @Binding var sort: BrowserSort
    @Binding var ascending: Bool
    let activate: () -> Void
    let open: (BrowserItem) -> Void
    let preview: (URL) -> Void
    let collect: ([URL]) -> Void
    let transfer: ([URL]) -> Void
    var moveTransfer: (([URL]) -> Void)? = nil
    let receive: ([URL]) -> Void
    var copyPath: (([URL], PathCopyFormat) -> Void)? = nil
    var rename: ((BrowserItem) -> Void)? = nil
    var commitRename: ((BrowserItem, String) -> Void)? = nil
    var duplicate: (([URL]) -> Void)? = nil
    var trash: (() -> Void)? = nil
    var deletePermanent: (() -> Void)? = nil
    var pinFolder: ((URL) -> Void)? = nil
    var openWith: (([URL]) -> Void)? = nil
    var editTags: (([URL]) -> Void)? = nil
    var compress: (([URL]) -> Void)? = nil
    var compareTwo: ((URL, URL) -> Void)? = nil
    var pasteHere: (() -> Void)? = nil
    let canTransfer: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(), table = FileTable()
        scroll.hasHorizontalScroller = true; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        table.allowsTypeSelect = true; table.allowsMultipleSelection = true; table.allowsEmptySelection = true
        table.floatsGroupRows = true; table.usesAlternatingRowBackgroundColors = true; table.style = .inset
        table.rowHeight = rowHeight; table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        let nameCol = NSTableColumn(identifier: .init("Name"))
        nameCol.title = "Name"; nameCol.width = 300; nameCol.minWidth = 140
        nameCol.sortDescriptorPrototype = NSSortDescriptor(key: "Name", ascending: true)
        table.addTableColumn(nameCol)

        for colID in ListColumnID.allCases {
            let column = NSTableColumn(identifier: .init(colID.rawValue))
            column.title = colID.rawValue
            column.width = colID.defaultWidth
            column.minWidth = 60
            if ["Size", "Modified", "Kind"].contains(colID.rawValue) {
                column.sortDescriptorPrototype = NSSortDescriptor(key: colID.rawValue, ascending: true)
            }
            column.isHidden = !visibleColumns.contains(colID)
            table.addTableColumn(column)
        }
        let headerMenu = NSMenu()
        headerMenu.delegate = context.coordinator.headerMenuDelegate
        context.coordinator.headerMenuDelegate.coordinator = context.coordinator
        table.headerView?.menu = headerMenu
        table.delegate = context.coordinator; table.dataSource = context.coordinator
        table.target = context.coordinator; table.doubleAction = #selector(Coordinator.openSelection)
        table.registerForDraggedTypes([.fileURL]); table.setDraggingSourceOperationMask(.copy, forLocal: true)
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.keyAction = { [weak coordinator = context.coordinator] key, modifiers in
            if key == 49 { coordinator?.previewSelection() }
            else if key == 36 { coordinator?.openSelection() }
            else if key == 51 && modifiers.contains(.command) {
                if modifiers.contains(.option) { coordinator?.deletePermanentSelection() }
                else { coordinator?.trashSelection() }
            }
        }
        table.activated = activate
        table.onSecondClickSelectedName = { [weak coordinator = context.coordinator] row in
            coordinator?.scheduleInlineRename(row: row)
        }
        table.onCancelPendingRename = { [weak coordinator = context.coordinator] in
            coordinator?.cancelPendingRename()
        }
        let menu = NSMenu(); menu.delegate = context.coordinator; table.menu = menu
        scroll.documentView = table; context.coordinator.table = table
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self; coordinator.table?.activated = activate
        guard let table = coordinator.table else { return }
        if table.rowHeight != rowHeight { table.rowHeight = rowHeight }
        for colID in ListColumnID.allCases {
            if let col = table.tableColumn(withIdentifier: .init(colID.rawValue)) {
                let shouldHide = !visibleColumns.contains(colID)
                if col.isHidden != shouldHide { col.isHidden = shouldHide }
            }
        }
        coordinator.updating = true
        let descriptor = NSSortDescriptor(key: sort.rawValue, ascending: ascending)
        if table.sortDescriptors.first != descriptor { table.sortDescriptors = [descriptor] }
        defer { coordinator.updating = false }
        let themeKey = "\(AppTheme.shared.accent.rawValue)|\(AppTheme.shared.tintOrdinaryFolders)"
        let signatures = items.map {
            "\($0.url.path)\u{0}\($0.size)\u{0}\($0.modified.timeIntervalSince1970)\u{0}\($0.directory)\u{0}\($0.link)\u{0}\($0.kind)\u{0}\($0.tagColors.map(\.rawValue))"
        }
        if coordinator.signatures != signatures || coordinator.grouped != grouped || coordinator.foldersFirst != foldersFirst || coordinator.themeKey != themeKey {
            coordinator.signatures = signatures; coordinator.grouped = grouped; coordinator.foldersFirst = foldersFirst; coordinator.themeKey = themeKey
            coordinator.rows = BrowserListRow.make(items, grouped: grouped, foldersFirst: foldersFirst); table.reloadData()
        }
        let indexes = IndexSet(coordinator.rows.indices.filter { coordinator.rows[$0].item.map { selection.contains($0.url) } ?? false })
        if table.selectedRowIndexes != indexes { table.selectRowIndexes(indexes, byExtendingSelection: false) }
    }

    @MainActor final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, NSTextFieldDelegate {
        var parent: NativeFileList
        weak var table: FileTable?
        var rows: [BrowserListRow] = []
        var grouped = false
        var foldersFirst = true
        var themeKey = ""
        var signatures: [String] = []
        var updating = false
        var lastSelectionChangeAt: Date = .distantPast
        var pendingRenameWorkItem: DispatchWorkItem?
        var editingItem: BrowserItem?
        var editingRow: Int?
        weak var editingField: NSTextField?
        var cancelledEditing = false
        let openWithDelegate = OpenWithNSMenuDelegate()
        let headerMenuDelegate = ColumnHeaderMenuDelegate()
        init(_ parent: NativeFileList) { self.parent = parent }
        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard rows.indices.contains(row) else { return nil }
            guard let item = rows[row].item else {
                guard tableColumn == nil || tableColumn?.identifier.rawValue == "Name" else { return nil }
                let label = NSTextField(labelWithString: rows[row].heading ?? "")
                label.font = .systemFont(ofSize: 11, weight: .semibold)
                label.textColor = .secondaryLabelColor
                return label
            }
            guard let column = tableColumn else { return nil }
            let identifier = column.identifier
            let cell = (tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView) ?? NSTableCellView()
            if cell.textField == nil {
                cell.identifier = identifier
                let text = NSTextField(labelWithString: ""); text.translatesAutoresizingMaskIntoConstraints = false
                text.lineBreakMode = .byTruncatingTail; text.font = .systemFont(ofSize: 12.5)
                cell.addSubview(text); cell.textField = text
                var leading = cell.leadingAnchor
                if identifier.rawValue == "Name" {
                    let icon = NSImageView(); icon.translatesAutoresizingMaskIntoConstraints = false
                    cell.addSubview(icon); cell.imageView = icon
                    NSLayoutConstraint.activate([
                        icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                        icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                        icon.widthAnchor.constraint(equalToConstant: 18),
                        icon.heightAnchor.constraint(equalToConstant: 18)
                    ])
                    leading = icon.trailingAnchor
                }
                NSLayoutConstraint.activate([
                    text.leadingAnchor.constraint(equalTo: leading, constant: 6),
                    text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                    text.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
                ])
            }
            switch identifier.rawValue {
            case "Name":
                if item.tagColors.isEmpty {
                    cell.textField?.stringValue = item.name
                } else {
                    let attr = NSMutableAttributedString(string: item.name + "  ", attributes: [.font: NSFont.systemFont(ofSize: 12.5)])
                    for color in item.tagColors.prefix(4) {
                        attr.append(NSAttributedString(string: "●", attributes: [.foregroundColor: color.nsColor, .font: NSFont.systemFont(ofSize: 9)]))
                    }
                    cell.textField?.attributedStringValue = attr
                }
                cell.imageView?.image = AppTheme.shared.icon(for: item.url, isDirectory: item.directory)
            case "Size":
                cell.textField?.stringValue = item.sizeLabel
                cell.textField?.textColor = .secondaryLabelColor
            case "Modified":
                cell.textField?.stringValue = item.modified.formatted(date: .abbreviated, time: .shortened)
                cell.textField?.textColor = .secondaryLabelColor
            case "Created":
                cell.textField?.stringValue = item.created == .distantPast ? "—" : item.created.formatted(date: .abbreviated, time: .shortened)
                cell.textField?.textColor = .secondaryLabelColor
            case "Kind":
                cell.textField?.stringValue = item.kind
                cell.textField?.textColor = .secondaryLabelColor
            case "Extension":
                cell.textField?.stringValue = item.ext.isEmpty ? "—" : "." + item.ext
                cell.textField?.textColor = .secondaryLabelColor
            case "Tags":
                let labels = (try? FileTags.labels(item.url)) ?? []
                cell.textField?.stringValue = labels.isEmpty ? "—" : labels.joined(separator: ", ")
                cell.textField?.textColor = .secondaryLabelColor
            case "Permissions":
                var st = stat()
                if item.url.path.withCString({ lstat($0, &st) }) == 0 {
                    cell.textField?.stringValue = String(format: "%04o", st.st_mode & 0o7777)
                } else {
                    cell.textField?.stringValue = "—"
                }
                cell.textField?.textColor = .secondaryLabelColor
            default:
                cell.textField?.stringValue = ""
            }
            return cell
        }

        func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { rows.indices.contains(row) && rows[row].heading != nil }
        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { rows.indices.contains(row) && rows[row].item != nil }
        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !updating, let descriptor = tableView.sortDescriptors.first,
                  let key = descriptor.key, let sort = BrowserSort(rawValue: key) else { return }
            parent.activate(); parent.sort = sort; parent.ascending = descriptor.ascending
        }
        func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
            guard tableColumn?.identifier.rawValue == "Name", rows.indices.contains(row) else { return nil }
            return rows[row].item?.name
        }
        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating, let table else { return }
            cancelPendingRename()
            lastSelectionChangeAt = Date()
            parent.activate()
            parent.selection = Set(table.selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0].item?.url : nil })
        }

        func cancelPendingRename() {
            pendingRenameWorkItem?.cancel()
            pendingRenameWorkItem = nil
        }

        func scheduleInlineRename(row: Int) {
            guard editingItem == nil,
                  Date().timeIntervalSince(lastSelectionChangeAt) >= 0.35,
                  rows.indices.contains(row),
                  rows[row].item != nil else { return }
            cancelPendingRename()
            let work = DispatchWorkItem { [weak self] in
                Task { @MainActor in
                    self?.beginInlineRename(row: row)
                }
            }
            pendingRenameWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.38, execute: work)
        }

        func beginInlineRename(row: Int) {
            guard let table,
                  rows.indices.contains(row),
                  let item = rows[row].item,
                  table.selectedRowIndexes == IndexSet(integer: row) else { return }
            let nameColIdx = table.column(withIdentifier: .init("Name"))
            guard nameColIdx >= 0,
                  let cell = table.view(atColumn: nameColIdx, row: row, makeIfNecessary: false) as? NSTableCellView,
                  let field = cell.textField else {
                parent.rename?(item)
                return
            }
            editingItem = item
            editingRow = row
            editingField = field
            cancelledEditing = false
            field.stringValue = item.name
            field.isEditable = true
            field.isSelectable = true
            field.isBezeled = true
            field.bezelStyle = .roundedBezel
            field.drawsBackground = true
            field.backgroundColor = .textBackgroundColor
            field.delegate = self
            table.window?.makeFirstResponder(field)
            if let editor = field.currentEditor() {
                editor.selectedRange = RenameSelection.range(for: item.name, isDirectory: item.directory)
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                cancelledEditing = true
                table?.window?.makeFirstResponder(table)
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                table?.window?.makeFirstResponder(table)
                return true
            }
            return false
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let item = editingItem, let field = editingField else { return }
            let newName = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let wasCancelled = cancelledEditing
            let row = editingRow

            field.isEditable = false
            field.isSelectable = false
            field.isBezeled = false
            field.drawsBackground = false
            field.delegate = nil

            editingItem = nil
            editingRow = nil
            editingField = nil
            cancelledEditing = false

            if !wasCancelled, !newName.isEmpty, newName != item.name {
                if let commit = parent.commitRename {
                    commit(item, newName)
                } else {
                    parent.rename?(item)
                }
            } else if let row, let table {
                let nameColIdx = table.column(withIdentifier: .init("Name"))
                if nameColIdx >= 0 {
                    table.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: nameColIdx))
                }
            }
        }
        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard rows.indices.contains(row) else { return nil }
            return rows[row].item?.url as NSURL?
        }
        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation: NSTableView.DropOperation) -> NSDragOperation {
            guard !urls(info).isEmpty else { return [] }
            tableView.setDropRow(-1, dropOperation: .on); return .copy
        }
        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
            let files = urls(info)
            guard !files.isEmpty else { return false }
            parent.activate(); parent.receive(files); return true
        }
        private func urls(_ info: NSDraggingInfo) -> [URL] {
            (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        }
        private var selected: [BrowserItem] { rows.compactMap(\.item).filter { parent.selection.contains($0.url) } }
        @objc func copySelection() {
            let urls = selected.map(\.url)
            guard !urls.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects(urls.map { $0 as NSURL })
        }
        @objc func pasteHere() { parent.pasteHere?() }
        @objc func openSelection() { cancelPendingRename(); parent.activate(); for item in selected { parent.open(item) } }
        @objc func openWithSelection() { parent.openWith?(selected.map(\.url)) }
        @objc func previewSelection() { if let item = selected.first { parent.preview(item.url) } }
        @objc func collectSelection() { parent.collect(selected.map(\.url)) }
        @objc func transferSelection() { parent.transfer(selected.map(\.url)) }
        @objc func moveTransferSelection() { parent.moveTransfer?(selected.map(\.url)) }
        @objc func renameSelection() {
            guard let table, table.selectedRowIndexes.count == 1, let row = table.selectedRowIndexes.first else {
                if let item = selected.first { parent.rename?(item) }
                return
            }
            beginInlineRename(row: row)
        }
        @objc func duplicateSelection() { parent.duplicate?(selected.map(\.url)) }
        @objc func editTagsSelection() { parent.editTags?(selected.map(\.url)) }
        @objc func compressSelection() { parent.compress?(selected.map(\.url)) }
        @objc func pinSelectedFolder() { if let dir = selected.first, dir.directory { parent.pinFolder?(dir.url) } }
        @objc func compareSelectedPair() {
            if selected.count == 2 { parent.compareTwo?(selected[0].url, selected[1].url) }
        }
        @objc func trashSelection() { parent.trash?() }
        @objc func deletePermanentSelection() { parent.deletePermanent?() }
        @objc func revealSelection() { NSWorkspace.shared.activateFileViewerSelecting(selected.map(\.url)) }
        @objc func copyPathFormatted(_ sender: NSMenuItem) {
            guard let raw = sender.representedObject as? String, let style = PathCopyFormat(rawValue: raw) else { return }
            parent.copyPath?(selected.map(\.url), style)
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let table else { return }
            if table.clickedRow >= 0, (!rows.indices.contains(table.clickedRow) || rows[table.clickedRow].item == nil) { return }
            if table.clickedRow >= 0, !table.selectedRowIndexes.contains(table.clickedRow) {
                table.selectRowIndexes(IndexSet(integer: table.clickedRow), byExtendingSelection: false)
            }
            guard !selected.isEmpty else { return }

            func add(_ title: String, _ action: Selector, enabled: Bool = true) {
                let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
                item.target = self; item.isEnabled = enabled; menu.addItem(item)
            }

            add("Open", #selector(openSelection))
            let openWithItem = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
            let openWithMenu = NSMenu()
            openWithDelegate.urls = selected.map(\.url)
            openWithMenu.delegate = openWithDelegate
            openWithItem.submenu = openWithMenu
            menu.addItem(openWithItem)
            add("Quick Look", #selector(previewSelection))
            menu.addItem(.separator())

            let copyItem = NSMenuItem(title: "Copy Path", action: nil, keyEquivalent: "")
            let copyMenu = NSMenu()
            for style in PathCopyFormat.allCases {
                let sub = NSMenuItem(title: style.rawValue, action: #selector(copyPathFormatted(_:)), keyEquivalent: "")
                sub.target = self; sub.representedObject = style.rawValue
                copyMenu.addItem(sub)
            }
            copyItem.submenu = copyMenu
            menu.addItem(copyItem)

            if selected.count == 1, selected[0].directory {
                add("Pin to Favorites…", #selector(pinSelectedFolder))
            }
            menu.addItem(.separator())

            if selected.count == 1 { add("Rename…", #selector(renameSelection)) }
            if selected.count == 2 && selected.allSatisfy({ !$0.directory }) {
                add("Compare Selected Files…", #selector(compareSelectedPair))
            }
            add("Copy", #selector(copySelection))
            add("Paste Items Here", #selector(pasteHere))
            add("Duplicate…", #selector(duplicateSelection))
            add("Copy to Other Pane", #selector(transferSelection), enabled: parent.canTransfer)
            add("Move to Other Pane…", #selector(moveTransferSelection), enabled: parent.canTransfer)
            add("Edit Tags…", #selector(editTagsSelection))
            add("Compress Here…", #selector(compressSelection))
            menu.addItem(.separator())
            add("Reveal in Finder", #selector(revealSelection))
            menu.addItem(.separator())
            add("Move to Trash…", #selector(trashSelection))
            add("Delete Immediately…", #selector(deletePermanentSelection))
            menu.autoenablesItems = false
        }
    }
}

@MainActor final class ColumnHeaderMenuDelegate: NSObject, NSMenuDelegate {
    weak var coordinator: NativeFileList.Coordinator?

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let coordinator else { return }
        let visible = coordinator.parent.visibleColumns
        for colID in ListColumnID.allCases {
            let item = NSMenuItem(title: colID.rawValue, action: #selector(toggleColumn(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = colID.rawValue
            item.state = visible.contains(colID) ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let reset = NSMenuItem(title: "Reset Default Columns", action: #selector(resetColumns), keyEquivalent: "")
        reset.target = self
        menu.addItem(reset)
    }

    @objc private func toggleColumn(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let colID = ListColumnID(rawValue: raw) else { return }
        coordinator?.parent.onToggleColumn?(colID)
    }

    @objc private func resetColumns() {
        coordinator?.parent.onResetColumns?()
    }
}

@MainActor final class FileTable: NSTableView {
    var keyAction: ((UInt16, NSEvent.ModifierFlags) -> Void)?
    var activated: (() -> Void)?
    var onSecondClickSelectedName: ((Int) -> Void)?
    var onCancelPendingRename: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        activated?()
        let point = convert(event.locationInWindow, from: nil)
        let clickedRow = row(at: point)
        let clickedCol = column(at: point)
        let nameCol = column(withIdentifier: .init("Name"))
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let wasSoleSelectedName =
            event.clickCount == 1 &&
            modifiers.isEmpty &&
            clickedRow >= 0 &&
            clickedCol == nameCol &&
            selectedRowIndexes == IndexSet(integer: clickedRow)

        if event.clickCount >= 2 {
            onCancelPendingRename?()
        }

        super.mouseDown(with: event)

        if wasSoleSelectedName && selectedRowIndexes == IndexSet(integer: clickedRow) {
            onSecondClickSelectedName?(clickedRow)
        }
    }

    override func keyDown(with event: NSEvent) {
        if currentEditor() == nil,
           event.keyCode == 49 || event.keyCode == 36 || (event.keyCode == 51 && event.modifierFlags.contains(.command)) {
            keyAction?(event.keyCode, event.modifierFlags)
        } else {
            super.keyDown(with: event)
        }
    }
}
