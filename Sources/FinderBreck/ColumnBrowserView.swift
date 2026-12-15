import SwiftUI
import AppKit
import FinderBreckCore

struct ColumnBrowserView: View {
    let workspace: Workspace
    @Bindable var tab: BrowserTab
    let activate: () -> Void
    @Binding var quickLook: URL?
    var onAction: ((PaneAction) -> Void)?
    @State private var focusedDirectory: URL?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(tab.columnDirectories, id: \.self) { directory in
                        BrowserColumn(
                            workspace: workspace,
                            tab: tab,
                            directory: directory,
                            activate: activate,
                            quickLook: $quickLook,
                            onAction: onAction,
                            focusedDirectory: $focusedDirectory
                        )
                        .id(directory)
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .clipped()
            .onChange(of: tab.url) {
                let paths = tab.columnDirectories
                if paths.count == 1 { tab.columnRoot = tab.url }
                Task { @MainActor in
                    await Task.yield()
                    proxy.scrollTo(tab.url, anchor: .trailing)
                }
            }
            .onChange(of: focusedDirectory) {
                if let focusedDirectory { proxy.scrollTo(focusedDirectory, anchor: .trailing) }
            }
        }
    }
}

private struct BrowserColumn: View {
    let workspace: Workspace
    let tab: BrowserTab
    let directory: URL
    let activate: () -> Void
    @Binding var quickLook: URL?
    var onAction: ((PaneAction) -> Void)?
    @Binding var focusedDirectory: URL?
    @State private var listing: BrowserTab?

    var body: some View {
        Group {
            if let listing {
                BrowserColumnContents(
                    workspace: workspace,
                    tab: tab,
                    directory: directory,
                    activate: activate,
                    quickLook: $quickLook,
                    onAction: onAction,
                    focusedDirectory: $focusedDirectory,
                    listing: listing
                )
            } else {
                ProgressView().frame(width: 225, height: 100)
            }
        }
        .task { if listing == nil { listing = BrowserTab(directory) } }
    }
}

private struct BrowserColumnContents: View {
    let workspace: Workspace
    @Bindable var tab: BrowserTab
    let directory: URL
    let activate: () -> Void
    @Binding var quickLook: URL?
    var onAction: ((PaneAction) -> Void)?
    @Binding var focusedDirectory: URL?
    @Bindable var listing: BrowserTab
    @Bindable private var theme = AppTheme.shared
    @Environment(\.colorScheme) private var scheme
    private var persistedWidth: CGFloat { tab.columnWidth(for: directory) }
    @State private var dragStartWidth: CGFloat?
    @State private var liveWidth: CGFloat?
    @State private var hoveringDivider = false
    private var width: CGFloat { liveWidth ?? persistedWidth }

    private var selectedIDs: Set<URL> {
        if tab.columnSelection.first?.url.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL {
            return tab.selection
        }
        let paths = tab.columnDirectories
        if let index = paths.firstIndex(of: directory), paths.indices.contains(index + 1) { return [paths[index + 1]] }
        return []
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text(directory.path == "/" ? "Macintosh HD" : directory.lastPathComponent)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    if listing.loading {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text("\(listing.visible.count)")
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .skeuoRecessed(cornerRadius: 4)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    LinearGradient(
                        colors: [SkeuoTokens.deckTop(scheme), SkeuoTokens.deckBottom(scheme)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(alignment: .bottom) { Rectangle().fill(SkeuoTokens.bottomSeam(scheme)).frame(height: 1) }
                .help(directory.path)

                if let error = listing.error {
                    VStack(spacing: 8) {
                        Image(systemName: "folder.badge.questionmark")
                        Text(error).font(.caption).foregroundStyle(.secondary)
                        Button("Try Again") { listing.reload() }
                    }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    NativeColumnList(
                        items: listing.visible,
                        directory: directory,
                        selectedURLs: selectedIDs,
                        isFocused: focusedDirectory == directory,
                        rowHeight: theme.density.rowHeight,
                        canTransfer: workspace.dual && !workspace.operationBusy,
                        onSelect: { items in
                            activate()
                            focusedDirectory = directory
                            tab.selectInColumn(items, directory: directory)
                        },
                        onOpen: { items in
                            open(items)
                        },
                        onQuickLook: { url in
                            quickLook = url
                        },
                        onFocusLeft: {
                            let paths = tab.columnDirectories
                            guard let index = paths.firstIndex(of: directory), index > 0 else { return }
                            focusedDirectory = paths[index - 1]
                        },
                        onFocusRight: {
                            let paths = tab.columnDirectories
                            guard let index = paths.firstIndex(of: directory), paths.indices.contains(index + 1) else { return }
                            focusedDirectory = paths[index + 1]
                        },
                        onCommitRename: { item, newName in
                            workspace.performRename(item: item, to: newName)
                        },
                        onCopyPath: { urls, style in
                            workspace.copyPaths(as: style, urls: urls)
                        },
                        onOpenInNewTab: { url in
                            activate()
                            workspace.active.add(url)
                        },
                        onPinFolder: { url in
                            onAction?(.pinFolder(url))
                        },
                        onBatchRename: { urls in
                            onAction?(.batchRename(urls))
                        },
                        onCompareTwo: { a, b in
                            onAction?(.compareTwoFiles(a, b))
                        },
                        onCopyFiles: { urls in
                            workspace.copyFiles(urls: urls)
                        },
                        onCutFiles: { urls in
                            workspace.cutFiles(urls: urls)
                        },
                        onPasteHere: {
                            activate()
                            workspace.pasteFilesSmart()
                        },
                        onDuplicate: { urls in
                            workspace.transferReview = TransferRequest(sources: urls, destination: directory, move: false, policy: .keepBoth)
                        },
                        onCopyToOtherPane: { urls in
                            activate()
                            workspace.transfer(urls, to: workspace.other.tab.url, move: false)
                        },
                        onMoveToOtherPane: { urls in
                            activate()
                            workspace.confirmMove(urls, to: workspace.other.tab.url)
                        },
                        onEditTags: { urls in
                            onAction?(.editTags(urls))
                        },
                        onCompress: { urls in
                            onAction?(.compress(urls, directory))
                        },
                        onTrash: { items in
                            tab.selectInColumn(items, directory: directory)
                            workspace.trashSelection()
                        },
                        onDeletePermanent: { items in
                            tab.selectInColumn(items, directory: directory)
                            workspace.deleteSelectionPermanently()
                        },
                        onReceiveDrop: { urls in
                            activate()
                            workspace.transfer(urls, to: directory, move: false)
                        }
                    )
                    .overlay {
                        if listing.visible.isEmpty && !listing.loading {
                            Text(listing.filter.isEmpty ? "Empty folder" : "No matching files")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .allowsHitTesting(false)
                        }
                    }
                }
            }
            .frame(width: width)

            ZStack {
                Rectangle()
                    .fill(dragStartWidth != nil ? theme.accentColor.opacity(0.75) : Color.primary.opacity(0.12))
                    .frame(width: dragStartWidth != nil ? 2 : 1)
            }
            .frame(width: 8)
            .contentShape(Rectangle())
            .onHover { hovering in
                if hovering && !hoveringDivider {
                    hoveringDivider = true
                    NSCursor.resizeLeftRight.push()
                } else if !hovering && hoveringDivider {
                    hoveringDivider = false
                    NSCursor.pop()
                }
            }
            .onTapGesture(count: 2) {
                let longest = listing.visible.map(\.name.count).max() ?? 16
                let fitted = min(480, max(180, CGFloat(longest) * 7.6 + 64))
                liveWidth = nil
                tab.setColumnWidth(fitted, for: directory)
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        if dragStartWidth == nil { dragStartWidth = persistedWidth }
                        let proposed = (dragStartWidth ?? persistedWidth) + value.translation.width
                        liveWidth = min(480, max(160, proposed))
                    }
                    .onEnded { value in
                        let finalWidth = min(480, max(160, (dragStartWidth ?? persistedWidth) + value.translation.width))
                        tab.setColumnWidth(finalWidth, for: directory)
                        dragStartWidth = nil
                        liveWidth = nil
                    }
            )
            .help("Drag to resize column (double-click to auto-fit)")
        }
        .frame(maxHeight: .infinity)
        .onAppear { syncOptions() }
        .onChange(of: tab.showHidden) { syncOptions() }
        .onChange(of: tab.sort) { syncOptions() }
        .onChange(of: tab.ascending) { syncOptions() }
        .onChange(of: tab.foldersFirst) { syncOptions() }
        .onChange(of: tab.filter) { syncOptions() }
        .onChange(of: tab.url) { syncOptions() }
        .onChange(of: tab.reloadRevision) { listing.reload() }
        .onChange(of: listing.items.map(\.url)) {
            guard tab.columnSelection.first?.url.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL else { return }
            let remaining = listing.items.filter { tab.selection.contains($0.url) }
            tab.columnSelection = remaining; tab.selection = Set(remaining.map(\.url))
        }
    }

    private func syncOptions() {
        let hiddenChanged = listing.showHidden != tab.showHidden
        listing.showHidden = tab.showHidden; listing.sort = tab.sort
        listing.ascending = tab.ascending; listing.foldersFirst = tab.foldersFirst
        listing.filter = directory.path == tab.url.path ? tab.filter : ""
        if hiddenChanged { listing.reload() }
    }

    private func open(_ items: [BrowserItem]) {
        activate()
        if let item = items.first, items.count == 1, item.directory {
            tab.selectInColumn(items, directory: directory)
            focusedDirectory = item.url
        } else {
            for item in items where !item.directory { workspace.open(item) }
        }
    }
}

// MARK: - Native AppKit Column Table

private struct NativeColumnList: NSViewRepresentable {
    let items: [BrowserItem]
    let directory: URL
    let selectedURLs: Set<URL>
    let isFocused: Bool
    let rowHeight: CGFloat
    let canTransfer: Bool
    let onSelect: ([BrowserItem]) -> Void
    let onOpen: ([BrowserItem]) -> Void
    let onQuickLook: (URL) -> Void
    let onFocusLeft: () -> Void
    let onFocusRight: () -> Void
    let onCommitRename: (BrowserItem, String) -> Void
    let onCopyPath: ([URL], PathCopyFormat) -> Void
    let onOpenInNewTab: (URL) -> Void
    let onPinFolder: (URL) -> Void
    let onBatchRename: ([URL]) -> Void
    let onCompareTwo: (URL, URL) -> Void
    let onCopyFiles: ([URL]) -> Void
    let onCutFiles: ([URL]) -> Void
    let onPasteHere: () -> Void
    let onDuplicate: ([URL]) -> Void
    let onCopyToOtherPane: ([URL]) -> Void
    let onMoveToOtherPane: ([URL]) -> Void
    let onEditTags: ([URL]) -> Void
    let onCompress: ([URL]) -> Void
    let onTrash: ([BrowserItem]) -> Void
    let onDeletePermanent: ([BrowserItem]) -> Void
    let onReceiveDrop: ([URL]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false

        let table = ColumnTableView()
        table.headerView = nil
        table.style = .inset
        table.intercellSpacing = NSSize(width: 0, height: 1)
        table.rowHeight = rowHeight
        table.allowsTypeSelect = true
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.usesAlternatingRowBackgroundColors = false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.backgroundColor = .clear

        let col = NSTableColumn(identifier: .init("ColumnItem"))
        col.resizingMask = .autoresizingMask
        table.addTableColumn(col)

        table.delegate = context.coordinator
        table.dataSource = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.openSelection)

        table.registerForDraggedTypes([.fileURL])
        table.setDraggingSourceOperationMask(.copy, forLocal: true)
        table.setDraggingSourceOperationMask(.copy, forLocal: false)

        table.onSecondClickSelectedName = { [weak coordinator = context.coordinator] row in
            coordinator?.scheduleInlineRename(row: row)
        }
        table.onCancelPendingRename = { [weak coordinator = context.coordinator] in
            coordinator?.cancelPendingRename()
        }
        table.onReclickExistingSelection = { [weak coordinator = context.coordinator] in
            coordinator?.notifySelectionChanged()
        }
        table.keyAction = { [weak coordinator = context.coordinator] keyCode, modifiers in
            coordinator?.handleKey(keyCode: keyCode, modifiers: modifiers)
        }

        let menu = NSMenu()
        menu.delegate = context.coordinator
        table.menu = menu

        scroll.documentView = table
        context.coordinator.table = table
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let table = coordinator.table else { return }

        if table.rowHeight != rowHeight { table.rowHeight = rowHeight }

        coordinator.updating = true
        defer { coordinator.updating = false }

        let themeKey = "\(AppTheme.shared.accent.rawValue)|\(AppTheme.shared.tintOrdinaryFolders)"
        let signatures = items.map {
            "\($0.url.path)\u{0}\($0.directory)\u{0}\($0.link)\u{0}\($0.tagColors.map(\.rawValue))"
        }
        if coordinator.editingItem == nil && (coordinator.signatures != signatures || coordinator.themeKey != themeKey) {
            coordinator.signatures = signatures
            coordinator.themeKey = themeKey
            coordinator.items = items
            table.reloadData()
        } else if coordinator.editingItem == nil {
            coordinator.items = items
        }

        let indexes = IndexSet(coordinator.items.indices.filter { selectedURLs.contains(coordinator.items[$0].url) })
        if table.selectedRowIndexes != indexes {
            table.selectRowIndexes(indexes, byExtendingSelection: false)
            if let first = indexes.first {
                table.scrollRowToVisible(first)
            }
        }

        if isFocused && !coordinator.wasFocused {
            if let window = table.window, !(window.firstResponder is NSTextView), window.firstResponder !== table {
                window.makeFirstResponder(table)
            }
        }
        coordinator.wasFocused = isFocused
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, NSTextFieldDelegate {
        var parent: NativeColumnList
        weak var table: ColumnTableView?
        var items: [BrowserItem] = []
        var signatures: [String] = []
        var themeKey = ""
        var updating = false
        var wasFocused = false
        var lastSelectionChangeAt: Date = .distantPast
        var pendingRenameWorkItem: DispatchWorkItem?
        var editingItem: BrowserItem?
        var editingRow: Int?
        weak var editingField: NSTextField?
        var cancelledEditing = false
        let openWithDelegate = OpenWithNSMenuDelegate()

        private static let cellID = NSUserInterfaceItemIdentifier("ColumnRowCell")
        private static let chevronImage: NSImage? = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9.5, weight: .semibold))
        private static let linkImage: NSImage? = NSImage(systemSymbolName: "arrow.turn.up.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9.5, weight: .regular))

        init(_ parent: NativeColumnList) { self.parent = parent }

        func numberOfRows(in tableView: NSTableView) -> Int { items.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard items.indices.contains(row) else { return nil }
            let item = items[row]
            let cell: ColumnRowCellView
            if let reused = tableView.makeView(withIdentifier: Self.cellID, owner: nil) as? ColumnRowCellView {
                cell = reused
            } else {
                cell = ColumnRowCellView()
                cell.identifier = Self.cellID
            }

            cell.imageView?.image = AppTheme.shared.icon(for: item.url, isDirectory: item.directory)
            if item.tagColors.isEmpty {
                cell.textField?.stringValue = item.name
            } else {
                let attr = NSMutableAttributedString(string: item.name + "  ", attributes: [.font: NSFont.systemFont(ofSize: 12.5)])
                for color in item.tagColors.prefix(4) {
                    attr.append(NSAttributedString(string: "●", attributes: [.foregroundColor: color.nsColor, .font: NSFont.systemFont(ofSize: 8.5)]))
                }
                cell.textField?.attributedStringValue = attr
            }

            if item.directory {
                cell.trailingBadge.image = Self.chevronImage
                cell.trailingBadge.isHidden = false
            } else if item.link {
                cell.trailingBadge.image = Self.linkImage
                cell.trailingBadge.isHidden = false
            } else {
                cell.trailingBadge.image = nil
                cell.trailingBadge.isHidden = true
            }
            cell.toolTip = item.url.path
            return cell
        }

        func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
            guard items.indices.contains(row) else { return nil }
            return items[row].name
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating else { return }
            notifySelectionChanged()
        }

        func notifySelectionChanged() {
            guard let table else { return }
            cancelPendingRename()
            lastSelectionChangeAt = Date()
            let chosen = table.selectedRowIndexes.compactMap { items.indices.contains($0) ? items[$0] : nil }
            parent.onSelect(chosen)
        }

        func handleKey(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
            switch keyCode {
            case 49: // Space
                if let first = selectedItems.first { parent.onQuickLook(first.url) }
            case 36: // Return
                openSelection()
            case 123: // Left arrow
                parent.onFocusLeft()
            case 124: // Right arrow
                parent.onFocusRight()
            case 51 where modifiers.contains(.command):
                guard !selectedItems.isEmpty else { return }
                if modifiers.contains(.option) {
                    parent.onDeletePermanent(selectedItems)
                } else {
                    parent.onTrash(selectedItems)
                }
            default:
                break
            }
        }

        // MARK: - Inline Rename (slow second-click + context menu)

        func cancelPendingRename() {
            pendingRenameWorkItem?.cancel()
            pendingRenameWorkItem = nil
        }

        func scheduleInlineRename(row: Int) {
            guard editingItem == nil,
                  Date().timeIntervalSince(lastSelectionChangeAt) >= 0.35,
                  items.indices.contains(row) else { return }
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
                  items.indices.contains(row),
                  table.selectedRowIndexes == IndexSet(integer: row),
                  let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? ColumnRowCellView,
                  let field = cell.textField else { return }
            let item = items[row]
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
                parent.onCommitRename(item, newName)
            } else if let row, let table {
                table.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: 0))
            }
        }

        // MARK: - Drag and Drop

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard items.indices.contains(row) else { return nil }
            return items[row].url as NSURL
        }

        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation: NSTableView.DropOperation) -> NSDragOperation {
            guard !droppedURLs(info).isEmpty else { return [] }
            tableView.setDropRow(-1, dropOperation: .on)
            return .copy
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
            let urls = droppedURLs(info)
            guard !urls.isEmpty else { return false }
            parent.onReceiveDrop(urls)
            return true
        }

        private func droppedURLs(_ info: NSDraggingInfo) -> [URL] {
            (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        }

        // MARK: - Context Menu & Actions

        private var selectedItems: [BrowserItem] {
            guard let table else { return [] }
            return table.selectedRowIndexes.compactMap { items.indices.contains($0) ? items[$0] : nil }
        }

        @objc func openSelection() {
            cancelPendingRename()
            guard editingItem == nil else { return }
            let chosen = selectedItems
            guard !chosen.isEmpty else { return }
            parent.onOpen(chosen)
        }

        @objc func previewSelection() {
            if let first = selectedItems.first { parent.onQuickLook(first.url) }
        }

        @objc func copyPathFormatted(_ sender: NSMenuItem) {
            guard let raw = sender.representedObject as? String, let style = PathCopyFormat(rawValue: raw) else { return }
            parent.onCopyPath(selectedItems.map(\.url), style)
        }

        @objc func openInNewTab() {
            if let dir = selectedItems.first, dir.directory { parent.onOpenInNewTab(dir.url) }
        }

        @objc func pinSelectedFolder() {
            if let dir = selectedItems.first, dir.directory { parent.onPinFolder(dir.url) }
        }

        @objc func renameSelection() {
            guard let table, table.selectedRowIndexes.count == 1, let row = table.selectedRowIndexes.first else { return }
            beginInlineRename(row: row)
        }

        @objc func batchRenameSelection() {
            parent.onBatchRename(selectedItems.map(\.url))
        }

        @objc func compareSelectedPair() {
            let chosen = selectedItems
            if chosen.count == 2 { parent.onCompareTwo(chosen[0].url, chosen[1].url) }
        }

        @objc func copySelection() { parent.onCopyFiles(selectedItems.map(\.url)) }
        @objc func cutSelection() { parent.onCutFiles(selectedItems.map(\.url)) }
        @objc func pasteHere() { parent.onPasteHere() }
        @objc func duplicateSelection() { parent.onDuplicate(selectedItems.map(\.url)) }
        @objc func copyToOtherPane() { parent.onCopyToOtherPane(selectedItems.map(\.url)) }
        @objc func moveToOtherPane() { parent.onMoveToOtherPane(selectedItems.map(\.url)) }
        @objc func editTagsSelection() { parent.onEditTags(selectedItems.map(\.url)) }
        @objc func compressSelection() { parent.onCompress(selectedItems.map(\.url)) }
        @objc func revealSelection() { DefaultFileBrowserManager.revealInAppleFinder(selectedItems.map(\.url)) }
        @objc func trashSelection() { parent.onTrash(selectedItems) }
        @objc func deletePermanentSelection() { parent.onDeletePermanent(selectedItems) }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let table else { return }
            if table.clickedRow >= 0 && items.indices.contains(table.clickedRow) && !table.selectedRowIndexes.contains(table.clickedRow) {
                table.selectRowIndexes(IndexSet(integer: table.clickedRow), byExtendingSelection: false)
            }
            let chosen = selectedItems
            let urls = chosen.map(\.url)
            guard !chosen.isEmpty else {
                let paste = NSMenuItem(title: "Paste Here", action: #selector(pasteHere), keyEquivalent: "")
                paste.target = self
                menu.addItem(paste)
                return
            }

            func add(_ title: String, _ action: Selector, enabled: Bool = true) {
                let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
                item.target = self
                item.isEnabled = enabled
                menu.addItem(item)
            }

            add("Open", #selector(openSelection))
            let openWithItem = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
            let openWithMenu = NSMenu()
            openWithDelegate.urls = urls
            openWithMenu.delegate = openWithDelegate
            openWithItem.submenu = openWithMenu
            menu.addItem(openWithItem)
            add("Quick Look", #selector(previewSelection))
            menu.addItem(.separator())

            let copyItem = NSMenuItem(title: "Copy Path", action: nil, keyEquivalent: "")
            let copyMenu = NSMenu()
            for style in PathCopyFormat.allCases {
                let sub = NSMenuItem(title: style.rawValue, action: #selector(copyPathFormatted(_:)), keyEquivalent: "")
                sub.target = self
                sub.representedObject = style.rawValue
                copyMenu.addItem(sub)
            }
            copyItem.submenu = copyMenu
            menu.addItem(copyItem)

            if chosen.count == 1, chosen[0].directory {
                add("Open in New Tab", #selector(openInNewTab))
                add("Pin to Favorites…", #selector(pinSelectedFolder))
            }
            menu.addItem(.separator())

            if chosen.count == 1 {
                add("Rename…", #selector(renameSelection))
            } else if chosen.count > 1 {
                add("Batch Rename (\(chosen.count))…", #selector(batchRenameSelection))
            }
            if chosen.count == 2 && chosen.allSatisfy({ !$0.directory }) {
                add("Compare Selected Files…", #selector(compareSelectedPair))
            }
            add("Copy", #selector(copySelection))
            add("Cut", #selector(cutSelection))
            add("Paste Here", #selector(pasteHere))
            add("Duplicate…", #selector(duplicateSelection))
            add("Copy to Other Pane", #selector(copyToOtherPane), enabled: parent.canTransfer)
            add("Move to Other Pane…", #selector(moveToOtherPane), enabled: parent.canTransfer)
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

private final class ColumnRowCellView: NSTableCellView {
    let trailingBadge = NSImageView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let icon = NSImageView()
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.imageScaling = .scaleProportionallyUpOrDown
        addSubview(icon)
        self.imageView = icon

        let text = NSTextField(labelWithString: "")
        text.translatesAutoresizingMaskIntoConstraints = false
        text.lineBreakMode = .byTruncatingTail
        text.font = .systemFont(ofSize: 12.5)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(text)
        self.textField = text

        trailingBadge.translatesAutoresizingMaskIntoConstraints = false
        trailingBadge.contentTintColor = .tertiaryLabelColor
        trailingBadge.imageScaling = .scaleProportionallyDown
        addSubview(trailingBadge)

        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 17),
            icon.heightAnchor.constraint(equalToConstant: 17),

            text.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 7),
            text.trailingAnchor.constraint(equalTo: trailingBadge.leadingAnchor, constant: -4),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),

            trailingBadge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            trailingBadge.centerYAnchor.constraint(equalTo: centerYAnchor),
            trailingBadge.widthAnchor.constraint(equalToConstant: 11),
            trailingBadge.heightAnchor.constraint(equalToConstant: 11)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

@MainActor
final class ColumnTableView: NSTableView {
    var keyAction: ((UInt16, NSEvent.ModifierFlags) -> Void)?
    var onSecondClickSelectedName: ((Int) -> Void)?
    var onCancelPendingRename: (() -> Void)?
    var onReclickExistingSelection: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let clickedRow = row(at: point)
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let priorSelection = selectedRowIndexes
        let wasAlreadyFirstResponder = (window?.firstResponder === self)
        let wasSoleSelected =
            event.clickCount == 1 &&
            modifiers.isEmpty &&
            clickedRow >= 0 &&
            priorSelection == IndexSet(integer: clickedRow)

        if event.clickCount >= 2 {
            onCancelPendingRename?()
        }

        super.mouseDown(with: event)

        if clickedRow >= 0 && selectedRowIndexes == priorSelection {
            if wasSoleSelected && wasAlreadyFirstResponder {
                onSecondClickSelectedName?(clickedRow)
            } else if event.clickCount == 1 {
                onReclickExistingSelection?()
            }
        }
    }

    override func keyDown(with event: NSEvent) {
        if currentEditor() == nil {
            let code = event.keyCode
            if code == 49 || code == 36 || code == 123 || code == 124 || (code == 51 && event.modifierFlags.contains(.command)) {
                keyAction?(code, event.modifierFlags)
                return
            }
        }
        super.keyDown(with: event)
    }
}
