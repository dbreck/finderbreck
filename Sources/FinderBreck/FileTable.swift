import SwiftUI
import AppKit
import FinderBreckCore

/// Files as native rows. List View shows columns and a header. Column View shows one of these per folder.
struct FileRows: NSViewRepresentable {
    let items: [BrowserItem]
    let selection: Set<URL>
    let look: FileLook
    let commands: FileCommands
    let requests: ViewRequests
    var order = BrowserOrder()
    var grouped = false
    /// List View's columns after Name. Nil for one column of Column View.
    var columns: [ListColumnID]?
    /// List View expanded folder state.
    var expanded: Set<URL> = []
    var expandedChildren: [URL: [BrowserItem]] = [:]
    var loadingExpanded: Set<URL> = []
    var expansionRevision = 0

    func makeCoordinator() -> FileTableController { FileTableController(self) }
    func makeNSView(context: Context) -> FileScrollView { context.coordinator.makeView() }
    func updateNSView(_ scroll: FileScrollView, context: Context) { context.coordinator.update(self) }
}

final class FileScrollView: NSScrollView {
    var resized: (() -> Void)?
    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize.width != frame.width
        super.setFrameSize(newSize)
        if changed { resized?() }
    }
}

@MainActor final class FileTableController: FileViewController, NSTableViewDataSource, NSTableViewDelegate {
    private static let nameID = NSUserInterfaceItemIdentifier("Name")
    private(set) var parent: FileRows
    private(set) weak var table: FileTable?
    private(set) var rows: [BrowserListRow] = []
    private var positions: [URL: Int]?
    private var columns: [ListColumnID]?
    private var folder: String?
    private var applied: Set<URL> = []
    private var updating = false
    private var scrollToTop = false
    private var listView: Bool { parent.columns != nil }

    init(_ parent: FileRows) { self.parent = parent; super.init(parent.commands) }

    func makeView() -> FileScrollView {
        let scroll = FileScrollView(), table = listView ? FileTable() : ColumnTableView()
        scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = listView; scroll.autohidesScrollers = true; scroll.drawsBackground = listView
        table.controller = self; self.table = table
        table.allowsTypeSelect = true; table.allowsMultipleSelection = true; table.allowsEmptySelection = true
        table.style = .inset; table.rowSizeStyle = .custom; table.floatsGroupRows = true
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.intercellSpacing = NSSize(width: listView ? 10 : 0, height: listView ? 0 : 1)
        if listView { let header = FileHeaderView(); header.controller = self; table.headerView = header } else { table.headerView = nil; table.backgroundColor = .clear }

        let name = NSTableColumn(identifier: Self.nameID)
        name.title = "Name"; name.minWidth = 60; name.sortDescriptorPrototype = NSSortDescriptor(key: BrowserSort.name.rawValue, ascending: true)
        table.addTableColumn(name)
        table.delegate = self; table.dataSource = self
        table.target = self; table.doubleAction = #selector(doubleClicked)
        table.registerForDraggedTypes(FileCommands.dropTypes)
        table.setDraggingSourceOperationMask([.copy, .move, .link, .generic], forLocal: true)
        table.setDraggingSourceOperationMask(Self.outgoing, forLocal: false)
        adopt(table)
        if listView { let choices = NSMenu(); choices.delegate = self; table.headerView?.menu = choices }
        scroll.documentView = table
        scroll.resized = { [weak self] in self?.fitColumns() }
        return scroll
    }

    // MARK: Updating

    func update(_ next: FileRows) {
        if isRenaming, folder != next.commands.folder.path { finishRename(save: true) }
        let previous = parent
        parent = next; commands = next.commands
        // A reload would throw away the name being typed. `finishRename` catches up.
        let expansionChanged = listView && (previous.expansionRevision != next.expansionRevision || previous.expanded != next.expanded)
        guard let table, !isRenaming else { if previous.items != next.items || previous.grouped != next.grouped || expansionChanged { behind = true }; return }
        updating = true
        let restyled = look != next.look
        let refilled = rows.isEmpty && !next.items.isEmpty || previous.items != next.items || previous.grouped != next.grouped || expansionChanged || behind
            || (next.grouped && previous.order.foldersFirst != next.order.foldersFirst)
        if folder != next.commands.folder.path { folder = next.commands.folder.path; scrollToTop = true }
        if restyled { look = next.look; restyle(table) }
        if let wanted = next.columns, restyled || columns != wanted { columns = wanted; arrange(wanted, in: table) }
        if refilled {
            rows = BrowserListRow.make(
                next.items,
                grouped: next.grouped,
                foldersFirst: next.order.foldersFirst,
                expanded: listView ? next.expanded : [],
                children: listView ? next.expandedChildren : [:],
                loading: listView ? next.loadingExpanded : []
            )
            positions = nil
            forgetTypedNames()
        }
        behind = false
        if refilled || restyled {
            // Stripes only behind files, not behind "This folder is empty".
            table.usesAlternatingRowBackgroundColors = listView && next.look.alternating && !rows.isEmpty
            table.reloadData()
        }
        if listView {
            let sort = NSSortDescriptor(key: next.order.sort.rawValue, ascending: next.order.ascending)
            if table.sortDescriptors.first != sort { table.sortDescriptors = [sort] }
        }
        if refilled && scrollToTop { scrollToTop = false; if !rows.isEmpty { table.scrollRowToVisible(0) } }
        if refilled || applied != next.selection {
            applied = next.selection
            let chosen = IndexSet(next.selection.compactMap(index(of:)))
            if table.selectedRowIndexes != chosen {
                table.selectRowIndexes(chosen, byExtendingSelection: false)
                if !listView, let first = chosen.first { table.scrollRowToVisible(first) }
            }
        }
        updating = false
        fulfil(next.requests, waiting: !applied.isEmpty && table.selectedRowIndexes.isEmpty)
    }
    override func catchUp() { update(parent) }
    func enteredWindow() { enteredWindow(parent.requests) }

    override func item(_ row: Int) -> BrowserItem? { rows.indices.contains(row) ? rows[row].item : nil }
    override func index(of url: URL) -> Int? {
        if positions == nil { positions = Dictionary(rows.enumerated().compactMap { index, row in row.item.map { ($0.url, index) } }, uniquingKeysWith: { first, _ in first }) }
        return positions?[url]
    }
    override var chosen: [BrowserItem] { table?.selectedRowIndexes.compactMap(item) ?? [] }
    override var listed: [BrowserItem] { rows.compactMap(\.item) }
    override func choose(_ row: Int) { table?.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
    override func scroll(to row: Int) { table?.scrollRowToVisible(row) }
    override var clicked: Int { table?.clickedRow ?? -1 }

    // MARK: Columns and type

    private func restyle(_ table: FileTable) {
        guard let look else { return }
        table.rowHeight = look.metrics.height
        dateStyles = [:]
        guard let header = table.headerView else { return }
        let height = ceil(24 * max(1, look.zoom))
        if header.frame.height != height { header.setFrameSize(NSSize(width: header.frame.width, height: height)); table.enclosingScrollView?.tile() }
        for column in table.tableColumns { styleHeader(of: column) }
    }
    private func styleHeader(of column: NSTableColumn) {
        // The header ignores a plain `font`.
        let line = NSMutableParagraphStyle()
        line.alignment = Self.trailing(column) ? .right : .left; line.lineBreakMode = .byTruncatingTail
        column.headerCell.attributedStringValue = NSAttributedString(string: column.title,
            attributes: [.font: ViewOptions.shared.nsFont(11, weight: .medium), .foregroundColor: NSColor.headerTextColor, .paragraphStyle: line])
    }
    private static func trailing(_ column: NSTableColumn) -> Bool { column.identifier.rawValue == ListColumnID.size.rawValue }

    private func arrange(_ wanted: [ListColumnID], in table: FileTable) {
        for column in table.tableColumns where column.identifier != Self.nameID && !wanted.contains(where: { $0.rawValue == column.identifier.rawValue }) { table.removeTableColumn(column) }
        for (index, id) in wanted.enumerated() {
            let place = NSUserInterfaceItemIdentifier(id.rawValue)
            if table.column(withIdentifier: place) < 0 {
                let column = NSTableColumn(identifier: place)
                column.title = id.headerTitle; column.minWidth = 40; column.maxWidth = 900
                if let sort = id.sort {
                    let defaultAscending = ![BrowserSort.size, .modified, .created, .added, .lastOpened, .rating].contains(sort)
                    column.sortDescriptorPrototype = NSSortDescriptor(key: sort.rawValue, ascending: defaultAscending)
                }
                styleHeader(of: column)
                table.addTableColumn(column)
            }
            let current = table.column(withIdentifier: place)
            if current != index + 1 { table.moveColumn(current, toColumn: index + 1) }
        }
        fitColumns()
    }
    private var fitting = false
    /// Name takes what is left. When the pane is narrow the other columns give way first, so names stay readable
    /// and nothing scrolls sideways. A width the user dragged is kept.
    func fitColumns() {
        guard !fitting, let table, let columns, let scroll = table.enclosingScrollView, scroll.contentSize.width > 80 else { return }
        fitting = true; defer { fitting = false }
        let options = ViewOptions.shared, zoom = options.zoom
        // The inset style keeps a margin on both sides of the rows.
        let margins = max(0, table.rect(ofColumn: 0).minX) * 2 + table.intercellSpacing.width * CGFloat(columns.count + 1)
        let available = scroll.contentSize.width - margins
        let wanted = columns.map { options.width(of: $0) }, kept = columns.map { options.listColumnWidths[$0.rawValue] != nil }
        let least = columns.indices.map { kept[$0] ? wanted[$0] : min(wanted[$0], options.leastWidth(of: columns[$0])) }
        let needed = least.reduce(0, +), spare = wanted.reduce(0, +) - needed
        let name = max(160 * zoom, available * 0.4)
        let share = spare > 0 ? min(1, max(0, (available - name - needed) / spare)) : 1
        var rest = available
        for (index, id) in columns.enumerated() {
            let width = floor(least[index] + (wanted[index] - least[index]) * share)
            if let column = table.tableColumn(withIdentifier: .init(id.rawValue)), column.width != width { column.width = width }
            rest -= width
        }
        table.tableColumn(withIdentifier: Self.nameID)?.width = max(120 * zoom, floor(rest))
        restyleDates()
    }
    /// Called when a drag in the header ends.
    func headerDragged(from before: [NSUserInterfaceItemIdentifier: CGFloat]) {
        guard let table, columns != nil else { return }
        let options = ViewOptions.shared
        let order = table.tableColumns.compactMap { ListColumnID(rawValue: $0.identifier.rawValue) }
        for column in table.tableColumns where before[column.identifier].map({ abs($0 - column.width) > 0.5 }) == true {
            guard column.identifier == Self.nameID else { options.listColumnWidths[column.identifier.rawValue] = column.width / options.zoom; continue }
            // Dragging the edge of Name shares the difference between the others.
            let others = table.tableColumns.dropFirst(), total = others.reduce(0) { $0 + $1.width }
            let left = total + (before[Self.nameID] ?? column.width) - column.width
            for other in others where total > 0 { options.listColumnWidths[other.identifier.rawValue] = max(44 * options.zoom, other.width * left / total) / options.zoom }
            break
        }
        if order != options.listColumns { columns = order; options.listColumns = order }
        fitColumns()
    }
    func tableView(_ tableView: NSTableView, shouldReorderColumn columnIndex: Int, toColumn newColumnIndex: Int) -> Bool { columnIndex > 0 && newColumnIndex != 0 }
    func tableView(_ tableView: NSTableView, sizeToFitWidthOfColumn column: Int) -> CGFloat {
        guard let look, tableView.tableColumns.indices.contains(column) else { return 100 }
        let id = tableView.tableColumns[column].identifier, details = ListColumnID(rawValue: id.rawValue)
        var widest: CGFloat = 40
        for row in rows.prefix(2000) {
            guard let item = row.item else { continue }
            let text = details.map { label(for: $0, item, date: .full) } ?? item.name
            let extraIndent: CGFloat = details == nil && listView ? CGFloat(row.depth) * ceil(18 * look.zoom) + ceil(16 * look.zoom) : 0
            widest = max(widest, (text as NSString).size(withAttributes: [.font: details == nil ? look.metrics.font : look.metrics.detailFont]).width + extraIndent)
        }
        return ceil(widest) + (details == nil ? look.metrics.icon + 60 * look.zoom : 14)
    }

    private var dateStyles: [String: DateLabel.Style] = [:]
    private func dateStyle(_ column: NSTableColumn) -> DateLabel.Style {
        if let known = dateStyles[column.identifier.rawValue] { return known }
        let style = DateLabel.style(fitting: column.width - 8, font: look?.metrics.detailFont ?? .systemFont(ofSize: 12))
        dateStyles[column.identifier.rawValue] = style
        return style
    }
    private func restyleDates() {
        guard let table, !dateStyles.isEmpty else { return }
        let before = dateStyles; dateStyles = [:]
        let changed = table.tableColumns.enumerated().filter { _, column in before[column.identifier.rawValue].map { $0 != dateStyle(column) } ?? false }.map(\.offset)
        let visible = table.rows(in: table.visibleRect)
        if !changed.isEmpty, visible.length > 0 { table.reloadData(forRowIndexes: IndexSet(integersIn: visible.location..<visible.location + visible.length), columnIndexes: IndexSet(changed)) }
    }

    // MARK: Cells

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard let look else { return 24 }
        if rows.indices.contains(row), rows[row].group != nil {
            return ceil(30 * max(1, look.zoom))
        }
        return look.metrics.height
    }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        if rows.indices.contains(row), rows[row].group != nil {
            let view = tableView.makeView(withIdentifier: GroupRowView.id, owner: nil) as? GroupRowView ?? GroupRowView()
            view.identifier = GroupRowView.id
            return view
        }
        let view = tableView.makeView(withIdentifier: FileRowView.id, owner: nil) as? FileRowView ?? FileRowView()
        view.identifier = FileRowView.id
        return view
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row), let look else { return nil }
        if let group = rows[row].group {
            guard tableColumn == nil || tableColumn?.identifier == Self.nameID else { return nil }
            let cell = tableView.makeView(withIdentifier: GroupHeadingCell.id, owner: nil) as? GroupHeadingCell ?? GroupHeadingCell()
            cell.show(group, accent: look.accent, zoom: look.zoom)
            return cell
        }
        let listRow = rows[row]
        guard let item = listRow.item else { return nil }
        guard let column = tableColumn else { return nil }
        if column.identifier == Self.nameID {
            let cell = tableView.makeView(withIdentifier: NameCell.id, owner: nil) as? NameCell ?? NameCell()
            let disclosure: NameCell.DisclosureState = !listView
                ? .none
                : !item.browsable
                    ? .hiddenGutter
                    : listRow.isLoadingChildren ? .loading : (listRow.isExpanded ? .expanded : .collapsed)
            cell.show(item, named: typedNames[item.url], look: look, chevron: !listView && item.browsable, depth: listView ? listRow.depth : 0, disclosure: disclosure)
            return cell
        }
        guard let id = ListColumnID(rawValue: column.identifier.rawValue) else { return nil }
        let cell = tableView.makeView(withIdentifier: TextCell.id, owner: nil) as? TextCell ?? TextCell(TextCell.id)
        if id.isAsync {
            cell.showAsync(column: id, of: item, font: look.metrics.detailFont, trailing: Self.trailing(column))
        } else {
            let isDate = [.modified, .created, .added, .lastOpened].contains(id)
            cell.show(label(for: id, item, date: isDate ? dateStyle(column) : .full), font: look.metrics.detailFont, trailing: Self.trailing(column))
        }
        cell.alphaValue = item.hidden || look.git?.marks[item.name] == .ignored ? 0.55 : 1
        return cell
    }
    private func label(for column: ListColumnID, _ item: BrowserItem, date: DateLabel.Style) -> String {
        switch column {
        case .size: return item.sizeLabel
        case .modified: return DateLabel.text(item.modified, date)
        case .created: return DateLabel.text(item.created, date)
        case .added: return DateLabel.text(item.added, date)
        case .lastOpened: return DateLabel.text(item.lastOpened, date)
        case .kind: return item.kind
        case .dimensions, .info, .comments, .rating, .version, .application: return ""
        case .ext: return item.ext.isEmpty ? "—" : "." + item.ext
        case .tags: return item.tagNames.isEmpty ? "—" : item.tagNames.joined(separator: ", ")
        case .permissions: return item.accessLabel
        case .group: return BrowserItemMetadata.groupName(for: item.gid)
        case .owner: return BrowserItemMetadata.ownerName(for: item.uid)
        case .label: return item.labelName.isEmpty ? "—" : item.labelName
        case .parent: return item.parentName
        case .path: return item.displayPath
        }
    }
    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { rows.indices.contains(row) && rows[row].group != nil }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { item(row) != nil }
    func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
        tableColumn?.identifier == Self.nameID ? item(row)?.name : nil
    }
    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard !updating, let chosen = tableView.sortDescriptors.first, let sort = chosen.key.flatMap(BrowserSort.init(rawValue:)) else { return }
        commands.activate()
        // Newest and largest first is what people sort by date or size to see.
        if commands.tab.sort != sort { commands.tab.sort = sort }
        commands.tab.ascending = chosen.ascending
    }

    // MARK: Selection and keys

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !updating else { return }
        reportSelection()
    }
    private func reportSelection() {
        selectionMoved()
        let chosen = chosen
        applied = Set(chosen.map(\.url))
        commands.select(chosen, among: listView ? [] : listed)
    }
    @objc private func doubleClicked() {
        stopWaitingToRename()
        guard !isRenaming, let table, table.clickedRow >= 0 else { return }
        commands.open(chosen)
    }
    /// Column View acts on this: clicking the highlighted folder in an earlier column goes back to it.
    func clickedSelectionAgain() { if listView { commands.activate() } else { reportSelection() } }
    func toggleDisclosure(at row: Int, recursive: Bool) {
        guard listView, rows.indices.contains(row), let item = rows[row].item, item.browsable else { return }
        stopWaitingToRename()
        commands.activate()
        commands.tab.toggleExpand(item.url, recursive: recursive)
    }
    /// ← collapses or steps out; → expands a folder or moves into its first child in List View.
    override func step(_ direction: Int) -> Bool {
        if !listView { commands.tab.stepColumn(direction, from: commands.folder); return true }
        guard let table else { return true }
        if table.selectedRowIndexes.count == 1, let row = table.selectedRowIndexes.first, rows.indices.contains(row), let item = rows[row].item {
            let entry = rows[row]
            if direction > 0 {
                if item.browsable {
                    commands.activate()
                    if !entry.isExpanded {
                        commands.tab.expand(item.url)
                    } else if rows.indices.contains(row + 1), rows[row + 1].depth > entry.depth {
                        choose(row + 1)
                        scroll(to: row + 1)
                    }
                }
                return true
            } else {
                if item.browsable, entry.isExpanded {
                    commands.activate()
                    commands.tab.collapse(item.url)
                    return true
                }
                if entry.depth > 0 {
                    // Jump selection up to the enclosing expanded folder row.
                    for parentRow in stride(from: row - 1, through: 0, by: -1) where rows[parentRow].item != nil && rows[parentRow].depth == entry.depth - 1 {
                        choose(parentRow)
                        scroll(to: parentRow)
                        return true
                    }
                }
                commands.activate()
                commands.tab.goUp()
                return true
            }
        }
        if direction < 0 { commands.activate(); commands.tab.goUp() }
        return true
    }
    override func editor(at row: Int) -> NameEditor? {
        table?.scrollRowToVisible(row)
        return table.flatMap { $0.view(atColumn: $0.column(withIdentifier: Self.nameID), row: row, makeIfNecessary: true) } as? NameCell
    }
    override func redraw(_ url: URL) {
        guard let table, let row = index(of: url) else { return }
        table.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: table.column(withIdentifier: Self.nameID)))
    }

    // MARK: Drag and drop

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? { item(row)?.url as NSURL? }
    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) { stopWaitingToRename() }
    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) { dragEnded(session, operation) }
    private func dropFolder(_ row: Int) -> BrowserItem? { item(row).flatMap { $0.browsable ? $0 : nil } }
    private func dropTargetURL(for row: Int) -> URL? {
        if let folder = dropFolder(row) { return folder.url }
        if listView, rows.indices.contains(row), rows[row].depth > 0, let child = rows[row].item {
            return child.url.deletingLastPathComponent()
        }
        return nil
    }
    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation: NSTableView.DropOperation) -> NSDragOperation {
        if proposedDropOperation == .on, let target = dropTargetURL(for: row) {
            let operation = commands.dropOperation(info, onto: target)
            if operation != [] { return operation }
        }
        tableView.setDropRow(-1, dropOperation: .on)
        return commands.dropOperation(info, onto: commands.folder)
    }
    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        let target = dropOperation == .on ? (dropTargetURL(for: row) ?? commands.folder) : commands.folder
        return commands.receive(info, into: target)
    }
    /// Holding a drag over a folder opens it.
    func folder(under info: NSDraggingInfo) -> BrowserItem? {
        guard let table else { return nil }
        return dropFolder(table.row(at: table.convert(info.draggingLocation, from: nil))).flatMap { commands.dropOperation(info, onto: $0.url) == [] ? nil : $0 }
    }
    func openDuringDrag(_ folder: BrowserItem) { commands.open([folder]) }

    // MARK: Menus

    override func menuNeedsUpdate(_ menu: NSMenu) { if menu === table?.headerView?.menu { fillColumnMenu(menu) } else { super.menuNeedsUpdate(menu) } }
    private func fillColumnMenu(_ menu: NSMenu) {
        let options = ViewOptions.shared
        menu.removeAllItems(); menu.autoenablesItems = false

        menu.addItem(.sectionHeader(title: "Columns"))
        var insertedName = false
        for column in ListColumnID.alphabetical {
            if !insertedName && column.menuTitle.localizedCaseInsensitiveCompare("Name") == .orderedDescending {
                let nameItem = NSMenuItem(title: "Name", action: nil, keyEquivalent: "")
                nameItem.state = .on
                nameItem.isEnabled = false
                menu.addItem(nameItem)
                insertedName = true
            }
            menu.add(column.menuTitle, checked: options.listColumns.contains(column)) { options.toggleListColumn(column) }
        }
        if !insertedName {
            let nameItem = NSMenuItem(title: "Name", action: nil, keyEquivalent: "")
            nameItem.state = .on
            nameItem.isEnabled = false
            menu.addItem(nameItem)
        }
        menu.addDivider()
        menu.add("Reset Columns") { [weak self] in options.resetListColumns(); self?.fitColumns() }

        menu.addDivider()
        menu.addItem(.sectionHeader(title: "Sort Direction"))
        menu.add("Sort Ascending", checked: commands.tab.ascending) { [weak self] in
            self?.commands.activate()
            self?.commands.tab.ascending = true
        }
        menu.add("Sort Descending", checked: !commands.tab.ascending) { [weak self] in
            self?.commands.activate()
            self?.commands.tab.ascending = false
        }

        menu.addDivider()
        menu.addItem(.sectionHeader(title: "Sort by"))
        for sort in BrowserSort.alphabetical {
            menu.add(sort.menuTitle, checked: commands.tab.sort == sort) { [weak self] in
                self?.commands.activate()
                self?.commands.tab.sort = sort
            }
        }
    }
}

// MARK: - Table views

class FileTable: NSTableView, NSSpringLoadingDestination {
    weak var controller: FileTableController?

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil), row = row(at: point), before = selectedRowIndexes
        if row >= 0, let cell = view(atColumn: 0, row: row, makeIfNecessary: false) as? NameCell, cell.disclosureContains(event.locationInWindow) {
            controller?.toggleDisclosure(at: row, recursive: event.modifierFlags.contains(.option))
            return
        }
        let plain = event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty
        let hadKeyboard = window?.firstResponder === self
        if event.clickCount > 1 { controller?.stopWaitingToRename() }
        super.mouseDown(with: event)
        guard row >= 0, selectedRowIndexes == before, event.clickCount == 1 else { return }
        let onName = (view(atColumn: 0, row: row, makeIfNecessary: false) as? NameCell)?.nameContains(event.locationInWindow) == true
        if plain, hadKeyboard, onName, before == IndexSet(integer: row) { controller?.clickedChosenName(row) } else { controller?.clickedSelectionAgain() }
    }
    override func keyDown(with event: NSEvent) { if controller?.key(event) != true { super.keyDown(with: event) } }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { controller?.enteredWindow() } }
    // The table is the only thing here that should own the file shortcuts, so keep Tab from landing on a name.
    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool { !(responder is NSTextField) && super.validateProposedFirstResponder(responder, for: event) }

    private var springFolder: BrowserItem?
    func springLoadingEntered(_ info: NSDraggingInfo) -> NSSpringLoadingOptions { springLoadingUpdated(info) }
    func springLoadingUpdated(_ info: NSDraggingInfo) -> NSSpringLoadingOptions {
        springFolder = controller?.folder(under: info)
        return springFolder == nil ? .disabled : .enabled
    }
    func springLoadingActivated(_ activated: Bool, draggingInfo: NSDraggingInfo) { if activated, let springFolder { controller?.openDuringDrag(springFolder) } }
    func springLoadingHighlightChanged(_ draggingInfo: NSDraggingInfo) {}
}
/// One folder in Column View.
final class ColumnTableView: FileTable {}

private final class FileHeaderView: NSTableHeaderView {
    weak var controller: FileTableController?
    override func mouseDown(with event: NSEvent) {
        let before = Dictionary(uniqueKeysWithValues: tableView?.tableColumns.map { ($0.identifier, $0.width) } ?? [])
        super.mouseDown(with: event)
        controller?.headerDragged(from: before)
    }
}

/// Selection in the app's own accent, darkened where needed so white names stay readable on it.
final class FileRowView: NSTableRowView {
    static let id = NSUserInterfaceItemIdentifier("FileRow")
    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        (isEmphasized ? AppTheme.shared.selectionColor : .unemphasizedSelectedContentBackgroundColor).setFill()
        // Neighbouring selected rows join into one shape.
        let rect = NSRect(x: 8, y: 0, width: bounds.width - 16, height: bounds.height), radius: CGFloat = 5
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        if isPreviousRowSelected { path.append(NSBezierPath(rect: NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: radius))) }
        if isNextRowSelected { path.append(NSBezierPath(rect: NSRect(x: rect.minX, y: rect.maxY - radius, width: rect.width, height: radius))) }
        path.windingRule = .nonZero
        path.fill()
    }
    override var isNextRowSelected: Bool { didSet { if isNextRowSelected != oldValue { needsDisplay = true } } }
    override var isPreviousRowSelected: Bool { didSet { if isPreviousRowSelected != oldValue { needsDisplay = true } } }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { isSelected && isEmphasized ? .emphasized : .normal }
}

// MARK: - Cells

final class NameCell: NSTableCellView, NameEditor {
    enum DisclosureState: Equatable { case none, hiddenGutter, collapsed, expanded, loading }
    static let id = NSUserInterfaceItemIdentifier("NameCell")
    private let disclosure = DisclosureChevron(), art = ArtView(), name = NSTextField(labelWithString: ""), badges = BadgeView()
    private var item: BrowserItem?
    private var metrics: RowMetrics?
    private var color = NSColor.labelColor
    private var editing = false
    private var depth = 0
    private var disclosureState: DisclosureState = .none
    private var zoom: CGFloat = 1

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        name.lineBreakMode = .byTruncatingMiddle; name.usesSingleLineMode = true; name.allowsExpansionToolTips = true
        name.cell?.isScrollable = false
        for view in [disclosure, art, name, badges] as [NSView] { addSubview(view) }
        textField = name
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ item: BrowserItem, named typed: String?, look: FileLook, chevron: Bool, depth: Int = 0, disclosure disclosureState: DisclosureState = .none) {
        self.item = item; metrics = look.metrics; self.depth = depth; self.disclosureState = disclosureState; self.zoom = look.zoom
        let mark = look.git?.marks[item.name], faded = item.hidden || mark == .ignored
        name.font = look.metrics.font
        name.stringValue = typed ?? item.name
        color = mark?.color ?? (item.brokenLink ? .secondaryLabelColor : .labelColor)
        art.alphaValue = faded ? 0.5 : 1; name.alphaValue = faded ? 0.6 : 1
        art.show(item, points: look.metrics.icon, thumbnails: look.thumbnails)
        disclosure.show(disclosureState, zoom: look.zoom)
        badges.show(BadgeView.Content(tags: item.tagColors, mark: mark, link: item.link, broken: item.brokenLink, cloud: item.onlineOnly, chevron: chevron), zoom: look.zoom)
        toolTip = [item.brokenLink ? "The original of this link can’t be found" : nil, item.onlineOnly ? "Online only. Opening it downloads it." : nil, mark?.title].compactMap { $0 }.joined(separator: "\n")
        if toolTip == "" { toolTip = nil }
        let notes = [item.browsable ? "folder" : item.kind, mark?.title, item.tagNames.isEmpty ? nil : "tags: " + item.tagNames.joined(separator: ", ")].compactMap { $0 }
        name.setAccessibilityLabel(([item.name] + notes).joined(separator: ", "))
        paint(); needsLayout = true
    }
    override var backgroundStyle: NSView.BackgroundStyle { didSet { if backgroundStyle != oldValue { paint() } } }
    private func paint() {
        let emphasized = backgroundStyle == .emphasized
        if !editing { name.textColor = emphasized ? .alternateSelectedControlTextColor : color }
        badges.emphasized = emphasized
        disclosure.emphasized = emphasized
    }

    private var nameFrame: NSRect = .zero
    override func resizeSubviews(withOldSize oldSize: NSSize) { arrange() }
    override func layout() { super.layout(); arrange() }
    private func arrange() {
        guard let metrics else { return }
        let icon = metrics.icon, height = ceil(metrics.font.ascender - metrics.font.descender + metrics.font.leading) + 2
        let indent = CGFloat(depth) * ceil(18 * zoom)
        let gutter: CGFloat = disclosureState == .none ? 0 : ceil(16 * zoom)
        disclosure.isHidden = disclosureState == .none || disclosureState == .hiddenGutter
        disclosure.frame = NSRect(x: indent, y: 0, width: gutter, height: bounds.height)
        art.frame = NSRect(x: indent + gutter + 2, y: ((bounds.height - icon) / 2).rounded(), width: icon, height: icon)
        let badgeWidth = min(badges.width, bounds.width / 2)
        badges.frame = NSRect(x: bounds.width - badgeWidth, y: 0, width: badgeWidth, height: bounds.height)
        let left = art.frame.maxX + max(5, icon * 0.2).rounded()
        nameFrame = NSRect(x: left, y: ((bounds.height - height) / 2).rounded(), width: max(0, badges.frame.minX - left - 2), height: height)
        name.frame = editing ? nameFrame.insetBy(dx: -2, dy: -2) : nameFrame
    }
    /// Hit target for the folder twirl chevron in List View.
    func disclosureContains(_ point: NSPoint) -> Bool {
        guard !disclosure.isHidden else { return false }
        let local = convert(point, from: nil)
        return disclosure.frame.insetBy(dx: -3, dy: 0).contains(local)
    }
    /// Only the letters count, so clicking the empty part of a row never starts a rename.
    func nameContains(_ point: NSPoint) -> Bool {
        let local = convert(point, from: nil), width = min(nameFrame.width, name.attributedStringValue.size().width + 8)
        return NSRect(x: nameFrame.minX - 2, y: 0, width: width + 4, height: bounds.height).contains(local)
    }

    var typedName: String { name.stringValue }
    func beginEditing(_ item: BrowserItem, delegate: NSTextFieldDelegate) {
        editing = true
        name.stringValue = item.name; name.textColor = .textColor; name.alphaValue = 1
        name.isEditable = true; name.isSelectable = true; name.isBordered = true; name.drawsBackground = true; name.backgroundColor = .textBackgroundColor
        name.cell?.isScrollable = true; name.delegate = delegate
        arrange()
        window?.makeFirstResponder(name)
        name.currentEditor()?.selectedRange = RenameSelection.range(for: item.name, isDirectory: item.browsable)
    }
    func endEditing() -> Bool {
        let hadKeyboard = name.currentEditor() != nil
        editing = false
        name.delegate = nil
        if hadKeyboard { name.abortEditing() }
        name.isEditable = false; name.isSelectable = false; name.isBordered = false; name.drawsBackground = false
        name.cell?.isScrollable = false; name.lineBreakMode = .byTruncatingMiddle
        paint(); needsLayout = true
        return hadKeyboard
    }

    override var draggingImageComponents: [NSDraggingImageComponent] {
        func component(_ key: NSDraggingItem.ImageComponentKey, _ view: NSView, _ frame: NSRect) -> NSDraggingImageComponent? {
            guard frame.width > 0, let image = view.snapshot() else { return nil }
            let part = NSDraggingImageComponent(key: key); part.contents = image; part.frame = frame
            return part
        }
        return [component(.icon, art, art.frame), component(.label, name, name.frame)].compactMap { $0 }
    }
}

/// Group section row drawn on the content canvas (not AppKit's header-gray chrome) so it never blends into column headers.
final class GroupRowView: NSTableRowView {
    static let id = NSUserInterfaceItemIdentifier("GroupRow")

    override var isGroupRowStyle: Bool {
        get { false }
        set { /* Prevent AppKit from painting the header-colored translucent group bar. */ }
    }
    override var isFloating: Bool {
        didSet { if isFloating != oldValue { needsDisplay = true } }
    }

    override func layout() {
        super.layout()
        for subview in subviews where subview is GroupHeadingCell {
            if subview.frame != bounds { subview.frame = bounds }
        }
    }

    private var isPinnedWhileScrolled: Bool {
        guard isFloating, let table = superview as? NSTableView, let clip = table.enclosingScrollView?.contentView else { return false }
        let top = clip.bounds.origin.y + clip.contentInsets.top
        return top > 4
    }

    override func drawSeparator(in dirtyRect: NSRect) {
        // Group headers use their own inline hairline rule; avoid AppKit's extra floating-row separator at scroll top.
    }

    override func drawBackground(in dirtyRect: NSRect) {
        let canvas = NSColor.alternatingContentBackgroundColors.first ?? .controlBackgroundColor
        canvas.setFill()
        dirtyRect.fill()
        if isPinnedWhileScrolled {
            let scale = window?.backingScaleFactor ?? 2
            let hairline = 1 / scale
            NSColor.separatorColor.withAlphaComponent(0.55).setFill()
            NSRect(x: 0, y: bounds.height - hairline, width: bounds.width, height: hairline).fill()
        }
    }
}

/// Accent-tinted section pill + extending hairline rule for grouped List View sections.
private final class GroupHeadingCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("GroupHeadingCell")
    private var group: BrowserListGroup?
    private var accent: AccentPreset = .magenta
    private var zoom: CGFloat = 1

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }

    func show(_ group: BrowserListGroup, accent: AccentPreset, zoom: CGFloat) {
        self.group = group
        self.accent = accent
        self.zoom = max(0.8, zoom)
        setAccessibilityLabel("\(group.title), \(group.count)")
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let group, bounds.width > 20, bounds.height > 8 else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let scale = window?.backingScaleFactor ?? 2
        let hairline = 1 / scale
        let accentColor = accent.nsColor

        // Align the pill's left edge with the inset file icons below, and run the rule to the inset right edge.
        let columnOrigin = (superview?.superview as? NSTableView).map { $0.rect(ofColumn: 0).minX } ?? 16
        let leadingPad: CGFloat = frame.minX < 4 ? max(10, columnOrigin + 2) : 2
        let trailingPad: CGFloat = frame.minX < 4 ? max(12, columnOrigin) : 4

        let titleFont = ViewOptions.shared.nsFont(11, weight: .semibold)
        let countFont = NSFont.monospacedDigitSystemFont(ofSize: ceil(10.5 * zoom), weight: .semibold)

        let iconTint = isDark
            ? (accentColor.blended(withFraction: 0.28, of: .white) ?? accentColor)
            : (accentColor.blended(withFraction: 0.18, of: .black) ?? accentColor)
        let titleColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.92 : 0.88)
        let countColor = isDark
            ? (accentColor.blended(withFraction: 0.42, of: .white) ?? accentColor)
            : (accentColor.blended(withFraction: 0.28, of: .black) ?? accentColor)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let titleAttr: [NSAttributedString.Key: Any] = [.font: titleFont, .foregroundColor: titleColor, .paragraphStyle: paragraph]
        let countAttr: [NSAttributedString.Key: Any] = [.font: countFont, .foregroundColor: countColor]

        let titleStr = NSAttributedString(string: group.title, attributes: titleAttr)
        let countStr = NSAttributedString(string: "\(group.count)", attributes: countAttr)
        let titleNatural = titleStr.size()
        let countSize = countStr.size()

        let symConfig = NSImage.SymbolConfiguration(pointSize: 10.5 * zoom, weight: .semibold)
            .applying(.init(paletteColors: [iconTint]))
        let iconImage = NSImage(systemSymbolName: group.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(symConfig)
        let iconWidth: CGFloat = iconImage != nil ? ceil(12 * zoom) : 0
        let iconGap: CGFloat = iconImage != nil ? ceil(5 * zoom) : 0

        let pillPadX = ceil(8 * zoom)
        let dividerGap = ceil(7 * zoom)
        let dividerWidth: CGFloat = 1
        let pillHeight = min(bounds.height - 4, ceil(20 * zoom))
        // Sit 1pt closer to the items below so the heading visually belongs to its section.
        let pillY = floor((bounds.height - pillHeight) / 2) + 1

        let fixedContent = pillPadX * 2 + iconWidth + iconGap + dividerGap * 2 + dividerWidth + ceil(countSize.width)
        let maxPillWidth = max(fixedContent + 24, bounds.width - leadingPad - trailingPad)
        let titleWidth = min(ceil(titleNatural.width), max(0, maxPillWidth - fixedContent))
        let pillWidth = min(maxPillWidth, fixedContent + titleWidth)
        let pillRect = NSRect(x: leadingPad, y: pillY, width: pillWidth, height: pillHeight)
        let pillRadius = min(pillHeight / 2, ceil(6 * zoom))

        // Subtle accent-washed pill chip.
        let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: pillRadius, yRadius: pillRadius)
        accentColor.withAlphaComponent(isDark ? 0.14 : 0.10).setFill()
        pillPath.fill()

        let strokeRect = pillRect.insetBy(dx: hairline / 2, dy: hairline / 2)
        let strokePath = NSBezierPath(roundedRect: strokeRect, xRadius: max(0, pillRadius - hairline / 2), yRadius: max(0, pillRadius - hairline / 2))
        strokePath.lineWidth = hairline
        accentColor.withAlphaComponent(isDark ? 0.30 : 0.22).setStroke()
        strokePath.stroke()

        // Leading kind symbol.
        var cursorX = pillRect.minX + pillPadX
        if let iconImage {
            let drawSize = iconImage.size
            let iconW = min(iconWidth, drawSize.width)
            let iconH = drawSize.height > 0 ? drawSize.height * (iconW / max(1, drawSize.width)) : iconW
            let iconRect = NSRect(
                x: cursorX + (iconWidth - iconW) / 2,
                y: pillRect.minY + (pillRect.height - iconH) / 2,
                width: iconW,
                height: iconH
            )
            iconImage.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            cursorX += iconWidth + iconGap
        }

        // Section title (slight downward optical nudge so cap-height centers inside the pill).
        let titleRect = NSRect(
            x: cursorX,
            y: pillRect.minY + (pillRect.height - titleNatural.height) / 2 + 0.5,
            width: titleWidth,
            height: titleNatural.height
        )
        titleStr.draw(in: titleRect)
        cursorX += titleWidth + dividerGap

        // Crisp vertical divider inside pill between title and count.
        let tickHeight = max(8, pillHeight - ceil(8 * zoom))
        let tickRect = NSRect(
            x: floor(cursorX),
            y: pillRect.minY + (pillRect.height - tickHeight) / 2,
            width: hairline,
            height: tickHeight
        )
        accentColor.withAlphaComponent(isDark ? 0.30 : 0.24).setFill()
        tickRect.fill()
        cursorX += dividerWidth + dividerGap

        // Tabular count.
        let countRect = NSRect(
            x: cursorX,
            y: pillRect.minY + (pillRect.height - countSize.height) / 2 + 0.5,
            width: ceil(countSize.width),
            height: countSize.height
        )
        countStr.draw(in: countRect)

        // Extending horizontal hairline rule across the entire rest of the row.
        let ruleStartX = pillRect.maxX + ceil(10 * zoom)
        let ruleEndX = bounds.width - trailingPad
        if ruleEndX - ruleStartX > 12 {
            let ruleY = floor(pillRect.midY)
            let ruleRect = NSRect(x: ruleStartX, y: ruleY, width: ruleEndX - ruleStartX, height: hairline)
            let startColor = accentColor.withAlphaComponent(isDark ? 0.32 : 0.24)
            let midColor = NSColor.separatorColor.withAlphaComponent(isDark ? 0.50 : 0.38)
            let endColor = NSColor.separatorColor.withAlphaComponent(isDark ? 0.14 : 0.10)
            if let gradient = NSGradient(colorsAndLocations: (startColor, 0.0), (midColor, 0.22), (endColor, 1.0)) {
                gradient.draw(in: ruleRect, angle: 0)
            } else {
                midColor.setFill()
                ruleRect.fill()
            }
        }
    }
}

/// Crisp disclosure triangle (`>` / `v`) for expanding folders inline in List View.
private final class DisclosureChevron: NSView {
    private var state: NameCell.DisclosureState = .none
    private var zoom: CGFloat = 1
    var emphasized = false { didSet { if emphasized != oldValue { needsDisplay = true } } }

    override var isFlipped: Bool { true }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }

    func show(_ state: NameCell.DisclosureState, zoom: CGFloat) {
        self.state = state
        self.zoom = zoom
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard state == .collapsed || state == .expanded || state == .loading else { return }
        let symbolName = state == .collapsed ? "chevron.right" : "chevron.down"
        let tint: NSColor = emphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor
        let config = NSImage.SymbolConfiguration(pointSize: max(8.5, 9.5 * zoom), weight: .semibold)
            .applying(.init(paletteColors: [tint]))
        guard let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: state == .collapsed ? "Expand folder" : "Collapse folder")?
            .withSymbolConfiguration(config) else { return }
        let size = image.size
        let rect = NSRect(
            x: ((bounds.width - size.width) / 2).rounded(),
            y: ((bounds.height - size.height) / 2).rounded(),
            width: size.width,
            height: size.height
        )
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: state == .loading ? 0.45 : 0.85, respectFlipped: true, hints: nil)
    }
}

/// Plain text for the columns after Name.
private final class TextCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("TextCell")
    private let label = NSTextField(labelWithString: "")
    private var request: FileArt.Request?

    init(_ id: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        identifier = id
        label.textColor = .secondaryLabelColor; label.usesSingleLineMode = true; label.allowsExpansionToolTips = true; label.lineBreakMode = .byTruncatingTail
        addSubview(label); textField = label
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func show(_ text: String, font: NSFont, trailing: Bool = false) {
        request?.cancel(); request = nil
        label.font = font; label.alignment = trailing ? .right : .left; label.stringValue = text
        needsLayout = true
    }
    func showAsync(column: ListColumnID, of item: BrowserItem, font: NSFont, trailing: Bool = false) {
        show("", font: font, trailing: trailing)
        let known = FileArt.shared.columnValue(for: column, of: item, request: &request) { [weak self] value in
            self?.label.stringValue = value.isEmpty ? "—" : value
        }
        if let known { label.stringValue = known.isEmpty ? "—" : known }
    }
    override func resizeSubviews(withOldSize oldSize: NSSize) { arrange() }
    override func layout() { super.layout(); arrange() }
    private func arrange() {
        let height = label.intrinsicContentSize.height
        label.frame = NSRect(x: 0, y: ((bounds.height - height) / 2).rounded(), width: bounds.width, height: height)
    }
}

