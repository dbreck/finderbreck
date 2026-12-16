import SwiftUI
import AppKit
import FinderBreckCore

/// Files as pictures, for Icon View.
struct FileGrid: NSViewRepresentable {
    let items: [BrowserItem]
    let selection: Set<URL>
    let look: FileLook
    let commands: FileCommands
    let requests: ViewRequests

    func makeCoordinator() -> FileGridController { FileGridController(self) }
    func makeNSView(context: Context) -> NSScrollView { context.coordinator.makeView() }
    func updateNSView(_ scroll: NSScrollView, context: Context) { context.coordinator.update(self) }
}

@MainActor final class FileGridController: FileViewController, NSCollectionViewDataSource, NSCollectionViewDelegate {
    private var parent: FileGrid
    private(set) weak var grid: FileGridView?
    private let layout = GridLayout()
    private var items: [BrowserItem] = []
    private var positions: [URL: Int]?
    private var applied: Set<URL> = []
    private var folder: String?
    /// Where the arrow keys are, and where a Shift selection started.
    private var cursor = 0, anchor = 0

    init(_ parent: FileGrid) { self.parent = parent; super.init(parent.commands) }

    func makeView() -> NSScrollView {
        let scroll = NSScrollView(), grid = FileGridView()
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.backgroundColor = .controlBackgroundColor
        grid.controller = self; self.grid = grid
        grid.collectionViewLayout = layout
        grid.register(GridCell.self, forItemWithIdentifier: GridCell.id)
        grid.isSelectable = true; grid.allowsMultipleSelection = true; grid.allowsEmptySelection = true
        grid.backgroundColors = [.clear]
        grid.delegate = self; grid.dataSource = self
        grid.registerForDraggedTypes(FileCommands.dropTypes)
        grid.setDraggingSourceOperationMask([.copy, .move, .link, .generic], forLocal: true)
        grid.setDraggingSourceOperationMask(Self.outgoing, forLocal: false)
        adopt(grid)
        scroll.documentView = grid
        return scroll
    }

    func update(_ next: FileGrid) {
        if isRenaming, folder != next.commands.folder.path { finishRename(save: true) }
        let previous = parent
        parent = next; commands = next.commands
        guard let grid, !isRenaming else { if previous.items != next.items { behind = true }; return }
        let restyled = look != next.look, entered = folder != next.commands.folder.path
        let refilled = items.isEmpty && !next.items.isEmpty || previous.items != next.items || behind
        behind = false; folder = next.commands.folder.path
        // Changing the size keeps the same files on screen.
        let top = restyled && !entered ? layout.first(in: grid.visibleRect) : nil
        if restyled {
            look = next.look
            let metrics = next.look.metrics, zoom = next.look.zoom
            layout.cell = NSSize(width: max(metrics.icon + 20 * zoom, 92 * zoom), height: metrics.height)
        }
        if refilled { items = next.items; positions = nil; forgetTypedNames() }
        if refilled || restyled { grid.reloadData() }
        if refilled && entered { grid.scroll(.zero) } else if let top, top > 0 { grid.layoutSubtreeIfNeeded(); grid.scroll(NSPoint(x: 0, y: layout.frame(top).minY - layout.inset)) }
        if refilled || restyled || applied != next.selection {
            applied = next.selection
            let chosen = Set(next.selection.compactMap { index(of: $0).map { IndexPath(item: $0, section: 0) } })
            if grid.selectionIndexPaths != chosen { grid.selectionIndexPaths = chosen }
            if chosen.count == 1 { cursor = chosen.first!.item; anchor = cursor }
        }
        fulfil(next.requests, waiting: !applied.isEmpty && grid.selectionIndexPaths.isEmpty)
    }
    override func catchUp() { update(parent) }
    func enteredWindow() { enteredWindow(parent.requests) }

    override func item(_ index: Int) -> BrowserItem? { items.indices.contains(index) ? items[index] : nil }
    override func index(of url: URL) -> Int? {
        if positions == nil { positions = Dictionary(items.enumerated().map { ($1.url, $0) }, uniquingKeysWith: { first, _ in first }) }
        return positions?[url]
    }
    override var listed: [BrowserItem] { items }
    override var chosen: [BrowserItem] { grid?.selectionIndexPaths.map(\.item).sorted().compactMap(item) ?? [] }
    override func choose(_ index: Int) { cursor = index; anchor = index; choose([index]) }
    private func choose(_ indexes: any Sequence<Int>) {
        grid?.selectionIndexPaths = Set(indexes.map { IndexPath(item: $0, section: 0) })
        reportSelection()
    }
    override func scroll(to index: Int) {
        guard items.indices.contains(index) else { return }
        grid?.layoutSubtreeIfNeeded(); grid?.scrollToVisible(layout.frame(index))
    }
    override func editor(at index: Int) -> NameEditor? {
        scroll(to: index)
        grid?.layoutSubtreeIfNeeded()
        return (grid?.item(at: index) as? GridCell)?.cell
    }
    override func redraw(_ url: URL) { if let index = index(of: url), let cell = grid?.item(at: index) as? GridCell { show(index, in: cell) } }
    override var clicked: Int { grid?.menuIndex ?? -1 }

    // MARK: Cells

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { items.count }
    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let cell = collectionView.makeItem(withIdentifier: GridCell.id, for: indexPath)
        if let cell = cell as? GridCell { show(indexPath.item, in: cell) }
        return cell
    }
    private func show(_ index: Int, in cell: GridCell) {
        guard let look, let item = item(index) else { return }
        cell.cell.emphasized = grid?.isEmphasized ?? false
        cell.cell.show(item, named: typedNames[item.url], look: look)
    }

    // MARK: Selection

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) { selectionChanged() }
    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) { selectionChanged() }
    private var reportPending = false
    /// One click can deselect one file and select another. The rest of the window hears about it once.
    private func selectionChanged() {
        guard !reportPending else { return }
        reportPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self, reportPending else { return }
            reportSelection()
        }
    }
    private func reportSelection() {
        reportPending = false
        selectionMoved()
        let chosen = chosen
        applied = Set(chosen.map(\.url))
        commands.select(chosen)
    }
    func clicked(_ index: Int, extending: Bool) { cursor = index; if !extending { anchor = index } }
    func clickedSelectionAgain() { commands.activate() }
    func doubleClicked() { stopWaitingToRename(); if !isRenaming { commands.open(chosen) } }

    override func key(_ event: NSEvent) -> Bool {
        if super.key(event) { return true }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift]), extending = flags == .shift
        guard flags.isEmpty || extending, !items.isEmpty else { return false }
        switch event.keyCode {
        case 123: move(by: -1, extending)
        case 124: move(by: 1, extending)
        case 125: move(by: layout.columns, extending)
        case 126: move(by: -layout.columns, extending)
        case 115: go(to: 0, extending)
        case 119: go(to: items.count - 1, extending)
        default:
            guard let match = typeSelect(event) else { return false }
            go(to: match, false)
        }
        return true
    }
    private func move(by distance: Int, _ extending: Bool) {
        guard !(grid?.selectionIndexPaths.isEmpty ?? true) else { go(to: distance > 0 ? 0 : items.count - 1, false); return }
        var target = cursor + distance
        // Down from the last full row reaches a shorter row below it.
        if target >= items.count, distance > 1, cursor / layout.columns < (items.count - 1) / layout.columns { target = items.count - 1 }
        guard items.indices.contains(target) else { return }
        go(to: target, extending)
    }
    private func go(to index: Int, _ extending: Bool) {
        cursor = index
        if !extending { anchor = index }
        choose(min(anchor, cursor)...max(anchor, cursor))
        scroll(to: index)
    }

    // MARK: Drag and drop

    func collectionView(_ collectionView: NSCollectionView, canDragItemsAt indexPaths: Set<IndexPath>, with event: NSEvent) -> Bool { !isRenaming }
    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? { item(indexPath.item)?.url as NSURL? }
    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forItemsAt indexPaths: Set<IndexPath>) { stopWaitingToRename() }
    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, dragOperation operation: NSDragOperation) { dragEnded(session, operation) }
    /// The folder under a drag, when it can take the files.
    func folder(under info: NSDraggingInfo) -> (index: Int, item: BrowserItem, operation: NSDragOperation)? {
        guard let grid, let index = grid.indexPathForItem(at: grid.convert(info.draggingLocation, from: nil))?.item, let item = item(index), item.browsable else { return nil }
        let operation = commands.dropOperation(info, onto: item.url)
        return operation == [] ? nil : (index, item, operation)
    }
    func collectionView(_ collectionView: NSCollectionView, validateDrop info: NSDraggingInfo, proposedIndexPath proposed: AutoreleasingUnsafeMutablePointer<NSIndexPath>, dropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
        if let target = folder(under: info) {
            proposed.pointee = NSIndexPath(forItem: target.index, inSection: 0); dropOperation.pointee = .on
            grid?.takesDrop = false
            return target.operation
        }
        let operation = commands.dropOperation(info, onto: commands.folder)
        proposed.pointee = NSIndexPath(forItem: items.count, inSection: 0); dropOperation.pointee = .before
        grid?.takesDrop = operation != []
        return operation
    }
    func collectionView(_ collectionView: NSCollectionView, acceptDrop info: NSDraggingInfo, indexPath: IndexPath, dropOperation: NSCollectionView.DropOperation) -> Bool {
        commands.receive(info, into: dropOperation == .on ? item(indexPath.item)?.url ?? commands.folder : commands.folder)
    }
    func openDuringDrag(_ folder: BrowserItem) { commands.open([folder]) }
}

// MARK: - Views

/// Equal cells that share out the width, so columns stay put however few files there are.
final class GridLayout: NSCollectionViewLayout {
    var cell = NSSize(width: 112, height: 136) { didSet { if cell != oldValue { invalidateLayout() } } }
    let inset: CGFloat = 12
    private(set) var columns = 1
    private let gap: CGFloat = 6
    private var count = 0, width: CGFloat = 0, stride: CGFloat = 112

    override func prepare() {
        guard let view = collectionView else { return }
        count = view.numberOfSections > 0 ? view.numberOfItems(inSection: 0) : 0
        width = view.enclosingScrollView?.contentSize.width ?? view.bounds.width
        let usable = max(cell.width, width - inset * 2)
        columns = max(1, Int(usable / cell.width))
        stride = usable / CGFloat(columns)
    }
    func frame(_ index: Int) -> NSRect {
        let left = (stride * CGFloat(index % columns)).rounded(), right = (stride * CGFloat(index % columns + 1)).rounded()
        return NSRect(x: inset + left, y: inset + CGFloat(index / columns) * (cell.height + gap), width: right - left, height: cell.height)
    }
    /// The first file on the top row of `rect`.
    func first(in rect: NSRect) -> Int? {
        let index = max(0, Int((rect.minY - inset + cell.height / 2) / (cell.height + gap))) * columns
        return index < count ? index : nil
    }
    override var collectionViewContentSize: NSSize {
        let rows = (count + columns - 1) / columns
        return NSSize(width: width, height: inset * 2 + CGFloat(rows) * cell.height + CGFloat(max(0, rows - 1)) * gap)
    }
    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        guard count > 0 else { return [] }
        let first = max(0, Int((rect.minY - inset) / (cell.height + gap))) * columns
        let last = min(count, (max(0, Int((rect.maxY - inset) / (cell.height + gap))) + 1) * columns)
        guard first < last else { return [] }
        return (first..<last).filter { frame($0).intersects(rect) }.map { attributes($0) }
    }
    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? { indexPath.item < count ? attributes(indexPath.item) : nil }
    private func attributes(_ index: Int) -> NSCollectionViewLayoutAttributes {
        let attributes = NSCollectionViewLayoutAttributes(forItemWith: IndexPath(item: index, section: 0))
        attributes.frame = frame(index)
        return attributes
    }
    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool { newBounds.width != width }
    // Files have no order to drop between.
    override func layoutAttributesForInterItemGap(before indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? { nil }
}

final class FileGridView: NSCollectionView, NSSpringLoadingDestination {
    weak var controller: FileGridController?
    private(set) var menuIndex = -1

    private func cell(at point: NSPoint) -> (index: Int, cell: GridCellView)? {
        guard let path = super.indexPathForItem(at: point), let cell = (item(at: path) as? GridCell)?.cell else { return nil }
        return (path.item, cell)
    }
    /// Only the picture and the name count as the file, so a selection can be dragged out from the space around them.
    override func indexPathForItem(at point: NSPoint) -> IndexPath? {
        guard let path = super.indexPathForItem(at: point) else { return nil }
        guard let cell = (item(at: path) as? GridCell)?.cell else { return path }
        return cell.contains(cell.convert(point, from: self)) ? path : nil
    }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil), index = indexPathForItem(at: point)?.item, before = selectionIndexPaths
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control]), hadKeyboard = window?.firstResponder === self
        if event.clickCount > 1 { controller?.stopWaitingToRename() }
        if let index { controller?.clicked(index, extending: flags.contains(.shift)) }
        super.mouseDown(with: event)
        guard let index else { return }
        if event.clickCount == 2 { controller?.doubleClicked(); return }
        guard event.clickCount == 1, selectionIndexPaths == before else { return }
        let onName = cell(at: point).map { $0.cell.nameContains($0.cell.convert(point, from: self)) } ?? false
        if flags.isEmpty, hadKeyboard, onName, before == [IndexPath(item: index, section: 0)] { controller?.clickedChosenName(index) } else { controller?.clickedSelectionAgain() }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        menuIndex = indexPathForItem(at: convert(event.locationInWindow, from: nil))?.item ?? -1
        return super.menu(for: event) ?? menu
    }
    override func keyDown(with event: NSEvent) { if controller?.key(event) != true { super.keyDown(with: event) } }

    // MARK: Focus

    var isEmphasized: Bool { window?.isKeyWindow == true && window?.firstResponder === self }
    private func updateEmphasis() { let emphasized = isEmphasized; for case let item as GridCell in visibleItems() { item.cell.emphasized = emphasized } }
    override func becomeFirstResponder() -> Bool { defer { DispatchQueue.main.async { [weak self] in self?.updateEmphasis() } }; return super.becomeFirstResponder() }
    override func resignFirstResponder() -> Bool { defer { DispatchQueue.main.async { [weak self] in self?.updateEmphasis() } }; return super.resignFirstResponder() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.removeObserver(self, name: name, object: nil)
            if let window { NotificationCenter.default.addObserver(self, selector: #selector(keyWindowChanged), name: name, object: window) }
        }
        if window != nil { controller?.enteredWindow() }
    }
    @objc private func keyWindowChanged() { updateEmphasis() }

    // MARK: Drops

    /// The folder on screen, rather than one in it, would get the files.
    var takesDrop = false { didSet { if takesDrop != oldValue { needsDisplay = true } } }
    override func draggingExited(_ sender: NSDraggingInfo?) { takesDrop = false; super.draggingExited(sender) }
    override func draggingEnded(_ sender: NSDraggingInfo) { takesDrop = false; super.draggingEnded(sender) }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard takesDrop else { return }
        AppTheme.shared.selectionColor.setStroke()
        let edge = NSBezierPath(roundedRect: visibleRect.insetBy(dx: 2, dy: 2), xRadius: 6, yRadius: 6); edge.lineWidth = 2; edge.stroke()
    }

    private var springFolder: BrowserItem?
    func springLoadingEntered(_ info: NSDraggingInfo) -> NSSpringLoadingOptions { springLoadingUpdated(info) }
    func springLoadingUpdated(_ info: NSDraggingInfo) -> NSSpringLoadingOptions {
        springFolder = controller?.folder(under: info)?.item
        return springFolder == nil ? .disabled : .enabled
    }
    func springLoadingActivated(_ activated: Bool, draggingInfo: NSDraggingInfo) { if activated, let springFolder { controller?.openDuringDrag(springFolder) } }
    func springLoadingHighlightChanged(_ draggingInfo: NSDraggingInfo) {}
}

final class GridCell: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("GridCell")
    let cell = GridCellView()
    override func loadView() { view = cell }
    override var isSelected: Bool { didSet { updateState() } }
    override var highlightState: NSCollectionViewItem.HighlightState { didSet { updateState() } }
    private func updateState() {
        cell.selected = highlightState == .forSelection || (isSelected && highlightState != .forDeselection)
        cell.takesDrop = highlightState == .asDropTarget
    }
    override func prepareForReuse() { super.prepareForReuse(); cell.clear() }
    override var draggingImageComponents: [NSDraggingImageComponent] { cell.dragComponents }
}

/// A picture with the name under it.
final class GridCellView: NSView, NameEditor {
    private let art = ArtView(), badges = BadgeView()
    private var look: FileLook?
    private var name = "", details = "", color = NSColor.labelColor, faded = false
    private var nameRect = NSRect.zero, detailRect = NSRect.zero
    private var request: FileArt.Request?
    private var field: NSTextField?
    var selected = false { didSet { if selected != oldValue { needsDisplay = true; setAccessibilitySelected(selected) } } }
    var takesDrop = false { didSet { if takesDrop != oldValue { needsDisplay = true } } }
    var emphasized = false { didSet { if emphasized != oldValue { needsDisplay = true } } }
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        badges.capsule = true
        addSubview(art); addSubview(badges)
        setAccessibilityElement(true); setAccessibilityRole(.staticText)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ item: BrowserItem, named typed: String?, look: FileLook) {
        self.look = look
        let mark = look.git?.marks[item.name]
        name = typed ?? item.name
        faded = item.hidden || mark == .ignored
        color = mark?.color ?? (item.brokenLink ? .secondaryLabelColor : .labelColor)
        art.alphaValue = faded ? 0.5 : 1
        art.show(item, points: look.metrics.icon, thumbnails: look.thumbnails)
        badges.show(BadgeView.Content(tags: item.tagColors, mark: mark, link: item.link, broken: item.brokenLink, cloud: item.onlineOnly), zoom: look.zoom)
        details = ""
        if look.details {
            let size = item.directory ? "" : item.sizeLabel
            let known = FileArt.shared.dimensions(of: item, request: &request) { [weak self] pixels in self?.showDetails(pixels.isEmpty ? size : pixels) }
            details = known.map { $0.isEmpty ? size : $0 } ?? ""
        } else { request?.cancel(); request = nil }
        let notes = [item.browsable ? "folder" : item.kind, mark?.title, item.tagNames.isEmpty ? nil : "tags: " + item.tagNames.joined(separator: ", ")].compactMap { $0 }
        setAccessibilityLabel(([item.name] + notes).joined(separator: ", "))
        toolTip = ([item.name] + [item.brokenLink ? "The original of this link can’t be found" : nil, item.onlineOnly ? "Online only. Opening it downloads it." : nil, mark?.title].compactMap { $0 }).joined(separator: "\n")
        needsLayout = true; needsDisplay = true
    }
    private func showDetails(_ text: String) { details = text; needsLayout = true; needsDisplay = true }
    func clear() { request?.cancel(); request = nil; art.clear(); selected = false; takesDrop = false }

    // MARK: Layout

    private static let drawing: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
    private static let centered: NSParagraphStyle = { let style = NSMutableParagraphStyle(); style.alignment = .center; return style }()
    private static let fitted = NSCache<NSString, NSString>()
    private static func height(_ text: String, _ font: NSFont, _ width: CGFloat) -> CGFloat {
        ceil((text as NSString).boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: drawing, attributes: [.font: font, .paragraphStyle: centered]).height)
    }
    /// Two lines at most, cut in the middle so the end of the name and its extension stay readable.
    static func fit(_ name: String, _ font: NSFont, _ width: CGFloat) -> String {
        let key = "\(name)|\(font.fontName)|\(font.pointSize)|\(Int(width))" as NSString
        if let known = fitted.object(forKey: key) { return known as String }
        let limit = height("Ag\nAg", font, width) + 0.5
        var result = name
        if height(name, font, width) > limit {
            let tail = String(name.suffix(min(name.count / 2, max(8, (name as NSString).pathExtension.count + 5))))
            let head = Array(name.dropLast(tail.count))
            var low = 1, high = head.count
            while low < high {
                let middle = (low + high + 1) / 2
                if height(String(head.prefix(middle)) + "…" + tail, font, width) <= limit { low = middle } else { high = middle - 1 }
            }
            result = String(head.prefix(low)).trimmingCharacters(in: .whitespaces) + "…" + tail
        }
        fitted.setObject(result as NSString, forKey: key)
        return result
    }
    private var shownName = ""
    override func layout() {
        super.layout()
        guard let look else { return }
        let metrics = look.metrics, zoom = look.zoom, top = (6 * zoom).rounded()
        art.frame = NSRect(x: ((bounds.width - metrics.icon) / 2).rounded(), y: top, width: metrics.icon, height: metrics.icon)
        let width = bounds.width - 10
        shownName = Self.fit(name, metrics.font, width)
        func place(_ text: String, _ font: NSFont, at y: CGFloat) -> NSRect {
            let size = (text as NSString).boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: Self.drawing, attributes: [.font: font, .paragraphStyle: Self.centered]).size
            return NSRect(x: ((bounds.width - ceil(size.width)) / 2).rounded(), y: y, width: ceil(size.width), height: ceil(size.height))
        }
        nameRect = place(shownName, metrics.font, at: art.frame.maxY + (7 * zoom).rounded())
        detailRect = details.isEmpty ? .zero : place(details, metrics.detailFont, at: nameRect.maxY + 2)
        // On the corner of a large picture, beside a small one.
        let picture = art.artFrame.offsetBy(dx: art.frame.minX, dy: art.frame.minY), badge = badges.width
        badges.frame = NSRect(x: min(bounds.width - badge - 2, picture.maxX - min(badge * 0.6, metrics.icon * 0.3)), y: max(0, picture.minY - 4 * zoom), width: badge, height: (16 * zoom).rounded())
        field?.frame = editorFrame
    }

    // MARK: Drawing

    private var nameBackground: NSRect { nameRect.insetBy(dx: -5, dy: -1.5) }
    private var artBackground: NSRect { art.frame.insetBy(dx: -5, dy: -4) }
    override func draw(_ dirtyRect: NSRect) {
        guard let look else { return }
        let highlight = emphasized || takesDrop ? AppTheme.shared.selectionColor : NSColor.unemphasizedSelectedContentBackgroundColor
        if selected || takesDrop {
            NSColor.labelColor.withAlphaComponent(0.1).setFill()
            NSBezierPath(roundedRect: artBackground, xRadius: 7, yRadius: 7).fill()
        }
        if takesDrop {
            highlight.setStroke()
            let edge = NSBezierPath(roundedRect: artBackground.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6); edge.lineWidth = 2; edge.stroke()
        }
        guard field == nil else { return }
        if selected { highlight.setFill(); NSBezierPath(roundedRect: nameBackground, xRadius: 4, yRadius: 4).fill() }
        let onAccent = selected && emphasized
        func write(_ text: String, _ rect: NSRect, _ font: NSFont, _ color: NSColor) {
            (text as NSString).draw(with: rect.insetBy(dx: -5, dy: 0), options: Self.drawing, attributes: [.font: font, .foregroundColor: color.withAlphaComponent(faded ? 0.6 * color.alphaComponent : color.alphaComponent), .paragraphStyle: Self.centered])
        }
        write(shownName, nameRect, look.metrics.font, onAccent ? .alternateSelectedControlTextColor : color)
        if !details.isEmpty { write(details, detailRect, look.metrics.detailFont, .secondaryLabelColor) }
    }
    func contains(_ point: NSPoint) -> Bool { artBackground.contains(point) || nameBackground.contains(point) || field?.frame.contains(point) == true }
    func nameContains(_ point: NSPoint) -> Bool { nameBackground.contains(point) }

    // MARK: Renaming

    var typedName: String { field?.stringValue ?? name }
    private var editorFrame: NSRect {
        guard let look else { return .zero }
        let height = min(3, max(1, (Self.height(field?.stringValue ?? name, look.metrics.font, bounds.width - 16) / Self.height("Ag", look.metrics.font, 1000)).rounded())) * Self.height("Ag", look.metrics.font, 1000) + 6
        return NSRect(x: 1, y: art.frame.maxY + 4, width: bounds.width - 2, height: height)
    }
    func beginEditing(_ item: BrowserItem, delegate: NSTextFieldDelegate) {
        let field = NSTextField(string: item.name)
        field.font = look?.metrics.font; field.alignment = .center; field.isBordered = true; field.drawsBackground = true
        field.cell?.wraps = true; field.cell?.isScrollable = false; field.lineBreakMode = .byWordWrapping; field.maximumNumberOfLines = 3
        field.delegate = delegate
        self.field = field
        addSubview(field)
        layoutSubtreeIfNeeded(); field.frame = editorFrame; needsDisplay = true
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = RenameSelection.range(for: item.name, isDirectory: item.browsable)
    }
    func endEditing() -> Bool {
        guard let field else { return false }
        let hadKeyboard = field.currentEditor() != nil
        field.delegate = nil
        if hadKeyboard { field.abortEditing() }
        field.removeFromSuperview(); self.field = nil
        needsDisplay = true
        return hadKeyboard
    }

    var dragComponents: [NSDraggingImageComponent] {
        let icon = NSDraggingImageComponent(key: .icon); icon.contents = art.snapshot(); icon.frame = art.frame
        guard nameRect.width > 0 else { return [icon] }
        let label = NSDraggingImageComponent(key: .label), text = shownName, font = look?.metrics.font ?? .systemFont(ofSize: 12), size = nameRect.size
        label.contents = NSImage(size: size, flipped: true) { rect in
            (text as NSString).draw(with: rect, options: Self.drawing, attributes: [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: Self.centered]); return true
        }
        label.frame = nameRect
        return [icon, label]
    }
}
