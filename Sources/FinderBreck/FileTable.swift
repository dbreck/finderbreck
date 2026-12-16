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
        guard let table, !isRenaming else { if previous.items != next.items || previous.grouped != next.grouped { behind = true }; return }
        updating = true
        let restyled = look != next.look
        let refilled = rows.isEmpty && !next.items.isEmpty || previous.items != next.items || previous.grouped != next.grouped || behind
            || (next.grouped && previous.order.foldersFirst != next.order.foldersFirst)
        if folder != next.commands.folder.path { folder = next.commands.folder.path; scrollToTop = true }
        if restyled { look = next.look; restyle(table) }
        if let wanted = next.columns, restyled || columns != wanted { columns = wanted; arrange(wanted, in: table) }
        if refilled { rows = BrowserListRow.make(next.items, grouped: next.grouped, foldersFirst: next.order.foldersFirst); positions = nil; forgetTypedNames() }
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
                column.title = id.rawValue; column.minWidth = 40; column.maxWidth = 900
                if let sort = id.sort { column.sortDescriptorPrototype = NSSortDescriptor(key: sort.rawValue, ascending: sort == .name || sort == .kind || sort == .ext) }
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
            widest = max(widest, (text as NSString).size(withAttributes: [.font: details == nil ? look.metrics.font : look.metrics.detailFont]).width)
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
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = tableView.makeView(withIdentifier: FileRowView.id, owner: nil) as? FileRowView ?? FileRowView()
        view.identifier = FileRowView.id
        return view
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row), let look else { return nil }
        guard let item = rows[row].item else {
            guard tableColumn == nil || tableColumn?.identifier == Self.nameID else { return nil }
            let cell = tableView.makeView(withIdentifier: TextCell.headingID, owner: nil) as? TextCell ?? TextCell(TextCell.headingID)
            cell.show(rows[row].heading ?? "", font: ViewOptions.shared.nsFont(11, weight: .semibold))
            return cell
        }
        guard let column = tableColumn else { return nil }
        if column.identifier == Self.nameID {
            let cell = tableView.makeView(withIdentifier: NameCell.id, owner: nil) as? NameCell ?? NameCell()
            cell.show(item, named: typedNames[item.url], look: look, chevron: !listView && item.browsable)
            return cell
        }
        guard let id = ListColumnID(rawValue: column.identifier.rawValue) else { return nil }
        let cell = tableView.makeView(withIdentifier: TextCell.id, owner: nil) as? TextCell ?? TextCell(TextCell.id)
        if id == .dimensions { cell.showDimensions(of: item, font: look.metrics.detailFont) }
        else { cell.show(label(for: id, item, date: [.modified, .created, .added].contains(id) ? dateStyle(column) : .full), font: look.metrics.detailFont, trailing: Self.trailing(column)) }
        cell.alphaValue = item.hidden || look.git?.marks[item.name] == .ignored ? 0.55 : 1
        return cell
    }
    private func label(for column: ListColumnID, _ item: BrowserItem, date: DateLabel.Style) -> String {
        switch column {
        case .size: return item.sizeLabel
        case .modified: return DateLabel.text(item.modified, date)
        case .created: return DateLabel.text(item.created, date)
        case .added: return DateLabel.text(item.added, date)
        case .kind: return item.kind
        case .dimensions: return ""
        case .ext: return item.ext.isEmpty ? "—" : "." + item.ext
        case .tags: return item.tagNames.isEmpty ? "—" : item.tagNames.joined(separator: ", ")
        case .permissions: return item.mode == 0 ? "—" : String(format: "%04o", item.mode)
        }
    }
    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { rows.indices.contains(row) && rows[row].heading != nil }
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
    /// ← goes out and → goes in, in List as well as Columns.
    override func step(_ direction: Int) -> Bool {
        if !listView { commands.tab.stepColumn(direction, from: commands.folder) }
        else if direction < 0 { commands.activate(); commands.tab.goUp() }
        else if chosen.count == 1, chosen[0].browsable { commands.open(chosen) }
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
    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation: NSTableView.DropOperation) -> NSDragOperation {
        if proposedDropOperation == .on, let target = dropFolder(row) {
            let operation = commands.dropOperation(info, onto: target.url)
            if operation != [] { return operation }
        }
        tableView.setDropRow(-1, dropOperation: .on)
        return commands.dropOperation(info, onto: commands.folder)
    }
    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        commands.receive(info, into: dropOperation == .on ? dropFolder(row)?.url ?? commands.folder : commands.folder)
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
        for column in ListColumnID.allCases { menu.add(column.rawValue, checked: options.listColumns.contains(column)) { options.toggleListColumn(column) } }
        menu.addDivider()
        menu.add("Reset Columns") { [weak self] in options.resetListColumns(); self?.fitColumns() }
    }
}

// MARK: - Table views

class FileTable: NSTableView, NSSpringLoadingDestination {
    weak var controller: FileTableController?

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil), row = row(at: point), before = selectedRowIndexes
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
    static let id = NSUserInterfaceItemIdentifier("NameCell")
    private let art = ArtView(), name = NSTextField(labelWithString: ""), badges = BadgeView()
    private var item: BrowserItem?
    private var metrics: RowMetrics?
    private var color = NSColor.labelColor
    private var editing = false

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        name.lineBreakMode = .byTruncatingMiddle; name.usesSingleLineMode = true; name.allowsExpansionToolTips = true
        name.cell?.isScrollable = false
        for view in [art, name, badges] as [NSView] { addSubview(view) }
        textField = name
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ item: BrowserItem, named typed: String?, look: FileLook, chevron: Bool) {
        self.item = item; metrics = look.metrics
        let mark = look.git?.marks[item.name], faded = item.hidden || mark == .ignored
        name.font = look.metrics.font
        name.stringValue = typed ?? item.name
        color = mark?.color ?? (item.brokenLink ? .secondaryLabelColor : .labelColor)
        art.alphaValue = faded ? 0.5 : 1; name.alphaValue = faded ? 0.6 : 1
        art.show(item, points: look.metrics.icon, thumbnails: look.thumbnails)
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
    }

    private var nameFrame: NSRect = .zero
    override func resizeSubviews(withOldSize oldSize: NSSize) { arrange() }
    override func layout() { super.layout(); arrange() }
    private func arrange() {
        guard let metrics else { return }
        let icon = metrics.icon, height = ceil(metrics.font.ascender - metrics.font.descender + metrics.font.leading) + 2
        art.frame = NSRect(x: 2, y: ((bounds.height - icon) / 2).rounded(), width: icon, height: icon)
        let badgeWidth = min(badges.width, bounds.width / 2)
        badges.frame = NSRect(x: bounds.width - badgeWidth, y: 0, width: badgeWidth, height: bounds.height)
        let left = art.frame.maxX + max(5, icon * 0.2).rounded()
        nameFrame = NSRect(x: left, y: ((bounds.height - height) / 2).rounded(), width: max(0, badges.frame.minX - left - 2), height: height)
        name.frame = editing ? nameFrame.insetBy(dx: -2, dy: -2) : nameFrame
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

/// Plain text: the columns after Name, and group headings.
private final class TextCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("TextCell"), headingID = NSUserInterfaceItemIdentifier("HeadingCell")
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
    func showDimensions(of item: BrowserItem, font: NSFont) {
        show("", font: font)
        let known = FileArt.shared.dimensions(of: item, request: &request) { [weak self] size in self?.label.stringValue = size.isEmpty ? "—" : size }
        if let known { label.stringValue = known.isEmpty ? "—" : known }
    }
    override func resizeSubviews(withOldSize oldSize: NSSize) { arrange() }
    override func layout() { super.layout(); arrange() }
    private func arrange() {
        let height = label.intrinsicContentSize.height
        label.frame = NSRect(x: 0, y: ((bounds.height - height) / 2).rounded(), width: bounds.width, height: height)
    }
}

