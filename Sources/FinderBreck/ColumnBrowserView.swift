import SwiftUI
import AppKit
import FinderBreckCore

struct ColumnBrowserView: View {
    let workspace: Workspace
    @Bindable var tab: BrowserTab
    let activate: () -> Void
    @Binding var quickLook: URL?
    var onAction: ((PaneAction) -> Void)?
    @FocusState private var focusedDirectory: URL?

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
    var focusedDirectory: FocusState<URL?>.Binding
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
                    focusedDirectory: focusedDirectory,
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
    var focusedDirectory: FocusState<URL?>.Binding
    @Bindable var listing: BrowserTab
    @Bindable private var theme = AppTheme.shared
    @Environment(\.colorScheme) private var scheme
    private var persistedWidth: CGFloat { tab.columnWidth(for: directory) }
    @State private var dragStartWidth: CGFloat?
    @State private var liveWidth: CGFloat?
    @State private var editingItemURL: URL?
    @State private var lastSelectedURL: URL?
    @State private var lastSelectedAt: Date = .distantPast
    @State private var pendingRenameTask: Task<Void, Never>?
    private var width: CGFloat { liveWidth ?? persistedWidth }

    private var selectedIDs: Set<URL> {
        if tab.columnSelection.first?.url.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL {
            return tab.selection
        }
        let paths = tab.columnDirectories
        if let index = paths.firstIndex(of: directory), paths.indices.contains(index + 1) { return [paths[index + 1]] }
        return []
    }

    private var selection: Binding<Set<URL>> {
        Binding(get: { selectedIDs }, set: { ids in
            activate(); focusedDirectory.wrappedValue = directory
            if ids.count == 1, let only = ids.first {
                if lastSelectedURL != only {
                    pendingRenameTask?.cancel()
                    if editingItemURL != only { editingItemURL = nil }
                    lastSelectedURL = only
                    lastSelectedAt = Date()
                }
            } else {
                pendingRenameTask?.cancel()
                editingItemURL = nil
                lastSelectedURL = nil
            }
            tab.selectInColumn(listing.visible.filter { ids.contains($0.url) }, directory: directory)
        })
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
                    List(listing.visible, selection: selection) { item in
                        HStack(spacing: 7) {
                            FileIcon(url: item.url, size: 17, isDirectory: item.directory)
                            if editingItemURL == item.url {
                                InlineRenameField(
                                    initialName: item.name,
                                    isDirectory: item.directory,
                                    fontSize: 12.5,
                                    onCommit: { newName in
                                        editingItemURL = nil
                                        workspace.performRename(item: item, to: newName)
                                    },
                                    onCancel: {
                                        editingItemURL = nil
                                    }
                                )
                                .frame(height: 20)
                            } else {
                                Text(item.name)
                                    .font(.system(size: 12.5))
                                    .lineLimit(1)
                                    .simultaneousGesture(
                                        TapGesture(count: 1).onEnded {
                                            handleFilenameClick(for: item)
                                        }
                                    )
                            }
                            Spacer(minLength: 4)
                            if editingItemURL != item.url {
                                TagDotsView(colors: item.tagColors, dotSize: 6.5)
                                if item.directory {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(.tertiary)
                                } else if item.link {
                                    Image(systemName: "arrow.turn.up.right")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .padding(.vertical, theme.density == .compact ? 0 : 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .tag(item.url)
                        .help(item.url.path)
                        .onDrag { NSItemProvider(object: item.url as NSURL) }
                    }
                    .listStyle(.plain)
                    .environment(\.defaultMinListRowHeight, theme.density.rowHeight)
                    .focused(focusedDirectory, equals: directory)
                    .accessibilityLabel("Column: \(directory.path)")
                    .overlay {
                        if listing.visible.isEmpty && !listing.loading {
                            Text(listing.filter.isEmpty ? "Empty folder" : "No matching files")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .allowsHitTesting(false)
                        }
                    }
                    .contextMenu(forSelectionType: URL.self) { ids in
                        let urls = Array(ids)
                        let items = listing.visible.filter { ids.contains($0.url) }
                        Button("Open") { open(ids) }
                        OpenWithSubmenu(urls: urls) { workspace.message = $0 }
                        Button("Quick Look") { quickLook = ids.first }
                        Divider()
                        Menu("Copy Path") {
                            ForEach(PathCopyFormat.allCases) { style in
                                Button(style.rawValue) { workspace.copyPaths(as: style, urls: urls) }
                            }
                        }
                        if items.count == 1, let only = items.first, only.directory {
                            Button("Open in New Tab") { activate(); workspace.active.add(only.url) }
                            Button("Pin to Favorites…") { onAction?(.pinFolder(only.url)) }
                        }
                        Divider()
                        if items.count == 1, let only = items.first {
                            Button("Rename…") {
                                pendingRenameTask?.cancel()
                                editingItemURL = only.url
                            }
                        } else if items.count > 1 {
                            Button("Batch Rename (\(items.count))…") { onAction?(.batchRename(urls)) }
                        }
                        if items.count == 2 && items.allSatisfy({ !$0.directory }) {
                            Button("Compare Selected Files…") { onAction?(.compareTwoFiles(items[0].url, items[1].url)) }
                        }
                        Button("Copy") { workspace.copyFiles(urls: urls) }
                        Button("Cut") { workspace.cutFiles(urls: urls) }
                        Button("Paste Here") { activate(); workspace.pasteFilesSmart() }
                        Button("Duplicate…") { workspace.transferReview = TransferRequest(sources: urls, destination: directory, move: false, policy: .keepBoth) }
                        Button("Copy to Other Pane") { activate(); workspace.transfer(urls, to: workspace.other.tab.url, move: false) }.disabled(!workspace.dual || workspace.operationBusy)
                        Button("Move to Other Pane…") { activate(); workspace.confirmMove(urls, to: workspace.other.tab.url) }.disabled(!workspace.dual || workspace.operationBusy)
                        Button("Edit Tags…") { onAction?(.editTags(urls)) }
                        Button("Compress Here…") { onAction?(.compress(urls, directory)) }
                        Divider()
                        Button("Reveal in Finder") { DefaultFileBrowserManager.revealInAppleFinder(urls) }
                        Divider()
                        Button("Move to Trash…", role: .destructive) {
                            tab.selectInColumn(items, directory: directory)
                            workspace.trashSelection()
                        }
                        Button("Delete Immediately…", role: .destructive) {
                            tab.selectInColumn(items, directory: directory)
                            workspace.deleteSelectionPermanently()
                        }
                    } primaryAction: { ids in open(ids) }
                    .onKeyPress(.space) {
                        guard editingItemURL == nil else { return .ignored }
                        quickLook = selectedIDs.first; return .handled
                    }
                    .onKeyPress(.return) {
                        guard editingItemURL == nil else { return .ignored }
                        open(selectedIDs); return .handled
                    }
                    .onKeyPress(.rightArrow) {
                        guard editingItemURL == nil else { return .ignored }
                        let paths = tab.columnDirectories
                        guard let index = paths.firstIndex(of: directory), paths.indices.contains(index + 1) else { return .ignored }
                        focusedDirectory.wrappedValue = paths[index + 1]; return .handled
                    }
                    .onKeyPress(.leftArrow) {
                        guard editingItemURL == nil else { return .ignored }
                        let paths = tab.columnDirectories
                        guard let index = paths.firstIndex(of: directory), index > 0 else { return .ignored }
                        focusedDirectory.wrappedValue = paths[index - 1]; return .handled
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
                if hovering { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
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
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return false }
            activate(); workspace.transfer(urls, to: directory, move: false); return true
        }
        .onAppear { syncOptions() }
        .onChange(of: focusedDirectory.wrappedValue) {
            guard focusedDirectory.wrappedValue == directory else { return }
            let values = listing.visible.filter { selectedIDs.contains($0.url) }
            activate(); tab.selectInColumn(values, directory: directory)
        }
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

    private func handleFilenameClick(for item: BrowserItem) {
        let flags = NSEvent.modifierFlags
        guard !flags.contains(.command), !flags.contains(.shift) else { return }
        guard editingItemURL == nil else { return }
        guard selectedIDs == [item.url], lastSelectedURL == item.url else {
            lastSelectedURL = item.url
            lastSelectedAt = Date()
            return
        }
        guard Date().timeIntervalSince(lastSelectedAt) >= 0.35 else { return }
        pendingRenameTask?.cancel()
        pendingRenameTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(380))
            guard !Task.isCancelled, selectedIDs == [item.url], editingItemURL == nil else { return }
            editingItemURL = item.url
        }
    }

    private func open(_ ids: Set<URL>) {
        pendingRenameTask?.cancel()
        pendingRenameTask = nil
        guard editingItemURL == nil else { return }
        activate()
        let items = listing.visible.filter { ids.contains($0.url) }
        if let item = items.first, items.count == 1, item.directory {
            tab.selectInColumn(items, directory: directory)
            focusedDirectory.wrappedValue = item.url
        } else {
            for item in items where !item.directory { workspace.open(item) }
        }
    }
}
