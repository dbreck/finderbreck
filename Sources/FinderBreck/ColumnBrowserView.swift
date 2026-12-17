import SwiftUI
import AppKit
import FinderBreckCore

/// A trail of folders side by side. Selecting a folder in one column lists it in the next.
struct ColumnBrowserView: View {
    let workspace: Workspace
    let tab: BrowserTab
    let active: Bool

    var body: some View {
        let trail = tab.columnDirectories
        let focused = (trail.first { $0.path == tab.focusedColumn?.path } ?? trail.last)?.path
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    // Paths rather than URLs: a folder keeps its column when its URL gains a trailing slash.
                    ForEach(trail, id: \.path) { folder in
                        FolderColumn(workspace: workspace, tab: tab, folder: folder, active: active, focused: folder.path == focused).id(folder.path)
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .clipped()
            .onChange(of: tab.url.path, initial: true) {
                if tab.columnDirectories.count == 1 && tab.columnRoot?.path != tab.url.path { tab.columnRoot = tab.url }
                let last = tab.url.path
                Task { @MainActor in await Task.yield(); proxy.scrollTo(last, anchor: .trailing) }
            }
            .onChange(of: focused) { if let focused { proxy.scrollTo(focused) } }
        }
    }
}

private struct FolderColumn: View {
    let workspace: Workspace
    let tab: BrowserTab
    let folder: URL
    let active: Bool
    let focused: Bool
    @State private var listing: BrowserTab?

    var body: some View {
        Group {
            if let listing {
                FolderColumnContents(workspace: workspace, tab: tab, folder: folder, active: active, focused: focused, listing: listing)
            } else { Color.clear.frame(width: tab.columnWidth(for: folder)) }
        }
        .onAppear {
            if listing == nil {
                let matching = folder.standardizedFileURL.path == tab.url.standardizedFileURL.path
                    && tab.items.first?.url.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path
                listing = BrowserTab(folder, arrangement: Self.arrangement(of: tab), seed: matching ? tab.items : [])
            }
        }
    }
    static func arrangement(of tab: BrowserTab) -> FolderArrangement { var value = tab.arrangement; value.view = .list; return value }
}

private struct FolderColumnContents: View {
    let workspace: Workspace
    let tab: BrowserTab
    let folder: URL
    let active: Bool
    let focused: Bool
    let listing: BrowserTab
    @Environment(\.colorScheme) private var scheme
    @State private var dragStart: Double?
    @State private var dragWidth: Double?
    @State private var overDivider = false

    /// The selection when it is in this column, otherwise the folder the next column shows.
    private var selection: Set<URL> {
        if let first = tab.columnSelection.first, first.url.deletingLastPathComponent().path == folder.path { return tab.selection }
        let trail = tab.columnDirectories
        guard let index = trail.firstIndex(where: { $0.path == folder.path }), trail.indices.contains(index + 1) else { return [] }
        let next = trail[index + 1].path
        return Set(listing.visible.first { $0.url.path == next }.map { [$0.url] } ?? [])
    }
    private var isLast: Bool { folder.path == tab.url.path }

    var body: some View {
        let options = ViewOptions.shared
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                header
                ZStack {
                    FileRows(items: listing.visible, selection: selection, look: FileLook(options.columns, git: listing.git),
                        commands: FileCommands(workspace: workspace, tab: tab, folder: folder),
                        requests: ViewRequests(wantsFocus: active && focused, focus: active && focused ? workspace.focusRevision : 0, reveal: tab.revealRevision, rename: tab.renameRequest))
                    FolderMessage(workspace: workspace, tab: tab, listing: listing, compact: true)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(width: dragWidth ?? tab.columnWidth(for: folder))
            divider
        }
        .frame(maxHeight: .infinity)
        .onChange(of: tab.arrangement) {
            let hidden = listing.showHidden
            listing.arrangement = FolderColumn.arrangement(of: tab)
            if listing.showHidden != hidden { listing.reload() }
        }
        .onChange(of: isLast ? tab.filter : "", initial: true) { _, filter in listing.filter = filter }
        .onChange(of: tab.refreshRevision) { listing.refresh() }
        .onChange(of: tab.recheckRevision) { listing.recheck() }
        .onChange(of: listing.reloadRevision) {
            if tab.columnSelection.first?.url.deletingLastPathComponent().path == folder.path { tab.pruneColumnSelection(to: listing.items) }
        }
        .task(id: "\(listing.reloadRevision)|\(listing.recheckRevision)") { await listing.followGit() }
    }

    private var header: some View {
        HStack(spacing: zoomed(6)) {
            Text(folder.displayName)
                .font(.ui(11, weight: .semibold))
                .foregroundStyle(focused && active ? .primary : .secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if listing.slow { ProgressView().controlSize(.mini) } else {
                Text("\(listing.visible.count)")
                    .font(.ui(9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, zoomed(5))
                    .padding(.vertical, 1)
                    .skeuoRecessed(cornerRadius: 4)
            }
        }
        .padding(.horizontal, zoomed(10))
        .padding(.vertical, zoomed(6))
        .background(LinearGradient(colors: [SkeuoTokens.deckTop(scheme), SkeuoTokens.deckBottom(scheme)], startPoint: .top, endPoint: .bottom))
        .overlay(alignment: .bottom) { Rectangle().fill(SkeuoTokens.bottomSeam(scheme)).frame(height: 1) }
        .help(folder.path)
    }

    private var divider: some View {
        Rectangle()
            .fill(dragStart != nil ? AppTheme.shared.accentColor.opacity(0.75) : Color.primary.opacity(0.12))
            .frame(width: dragStart != nil ? 2 : 1)
            .frame(width: 8)
            .contentShape(Rectangle())
            .onHover { hovering in
                guard hovering != overDivider else { return }
                overDivider = hovering
                if hovering { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .onTapGesture(count: 2) { tab.setColumnWidth(fittedWidth, for: folder) }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        if dragStart == nil { dragStart = tab.columnWidth(for: folder) }
                        dragWidth = min(480, max(160, (dragStart ?? 220) + value.translation.width))
                    }
                    .onEnded { _ in
                        if let dragWidth { tab.setColumnWidth(dragWidth, for: folder) }
                        dragStart = nil; dragWidth = nil
                    }
            )
            .help("Drag to resize. Double-click to fit the names.")
    }
    private var fittedWidth: Double {
        let metrics = ViewOptions.shared.metrics(ViewOptions.shared.columns)
        let widest = listing.visible.prefix(2000).map { ($0.name as NSString).size(withAttributes: [.font: metrics.font]).width }.max() ?? 120
        return widest + metrics.icon + 66 * ViewOptions.shared.zoom
    }
}
