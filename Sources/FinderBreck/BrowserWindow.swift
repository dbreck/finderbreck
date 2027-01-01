import SwiftUI
import AppKit
import FinderBreckCore

struct BrowserWindow: View {
    @Bindable var workspace: Workspace

    @AppStorage("layout.sidebarWidth") private var sidebarWidth: Double = 220
    @AppStorage("layout.leftModuleWidth") private var leftModuleWidth: Double = 290
    @AppStorage("layout.rightModuleWidth") private var rightModuleWidth: Double = 310
    @AppStorage("layout.topModuleHeight") private var topModuleHeight: Double = 220
    @AppStorage("layout.bottomModuleHeight") private var bottomModuleHeight: Double = 240
    @AppStorage("layout.dualHorizontalRatio") private var dualHorizontalRatio: Double = 0.5
    @AppStorage("layout.dualVerticalRatio") private var dualVerticalRatio: Double = 0.5

    var body: some View {
        let folder = workspace.active.tab.url
        layout
            .font(.ui(13))
            .controlSize(ViewOptions.shared.zoom >= 1.25 ? .large : .regular)
            .navigationTitle(folder.displayName)
            .navigationDocument(folder)
            .toolbar(id: "finderbreck-main-toolbar") {
                navigationToolbar
                actionToolbar
                utilityToolbar
                conversionToolbar
            }
            .overlay { if workspace.showingPalette { CommandPalette(workspace: workspace) } }
            .sheet(item: $workspace.sheet) { SheetContent(workspace: workspace, kind: $0.kind).font(.ui(13)) }
            .modifier(MessageAlert(workspace: workspace))
    }

    // MARK: - Layout

    private func visible(_ module: BrowserModule) -> Bool {
        switch module {
        case .inspector: return workspace.inspector
        case .shelf: return workspace.shelfVisible
        case .terminal: return workspace.shellVisible
        }
    }
    private func modules(at edge: DockEdge) -> [BrowserModule] { workspace.layout.modules(at: edge).filter(visible) }

    /// Panel sizes are stored at 100% zoom, so everything keeps its proportions when the interface grows.
    private func scaled(_ stored: Binding<Double>) -> Binding<Double> {
        let zoom = ViewOptions.shared.zoom
        return Binding(get: { stored.wrappedValue * zoom }, set: { stored.wrappedValue = $0 / zoom })
    }
    private func size(_ stored: Double, in range: ClosedRange<Double>) -> Double {
        min(range.upperBound, max(range.lowerBound, stored)) * ViewOptions.shared.zoom
    }
    private func dragRange(_ range: ClosedRange<Double>) -> ClosedRange<Double> {
        let zoom = ViewOptions.shared.zoom
        return range.lowerBound * zoom ... range.upperBound * zoom
    }

    private var layout: some View {
        let left = modules(at: .left), right = modules(at: .right), top = modules(at: .top), bottom = modules(at: .bottom)
        return HStack(spacing: 0) {
            FavoritesSidebar(workspace: workspace, store: .shared)
                .frame(width: size(sidebarWidth, in: 170...340))
                .clipped()
            PaneSplitter(axis: .horizontal, value: scaled($sidebarWidth), range: dragRange(170...340), invertDelta: false)

            if !left.isEmpty {
                content(of: left, at: .left).frame(width: size(leftModuleWidth, in: 240...540))
                PaneSplitter(axis: .horizontal, value: scaled($leftModuleWidth), range: dragRange(240...540), invertDelta: false)
            }

            VStack(spacing: 0) {
                if workspace.bookmarksVisible && !workspace.bookmarks.items.isEmpty { BookmarkBar(workspace: workspace) }
                VStack(spacing: 0) {
                    if !top.isEmpty {
                        let range: ClosedRange<Double> = top == [.shelf] ? 80...150 : 140...480
                        content(of: top, at: .top).frame(height: size(topModuleHeight, in: range))
                        PaneSplitter(axis: .vertical, value: scaled($topModuleHeight), range: dragRange(range), invertDelta: false)
                    }
                    if workspace.dual {
                        DualPaneSplit(
                            stacked: workspace.stackedPanes,
                            ratio: workspace.stackedPanes ? $dualVerticalRatio : $dualHorizontalRatio
                        ) {
                            PaneView(workspace: workspace, pane: workspace.left, isRight: false)
                        } second: {
                            PaneView(workspace: workspace, pane: workspace.right, isRight: true)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        PaneView(workspace: workspace, pane: workspace.left, isRight: false).frame(minHeight: 180)
                    }
                    if !bottom.isEmpty {
                        let range: ClosedRange<Double> = bottom == [.shelf] ? 80...150 : 140...480
                        PaneSplitter(axis: .vertical, value: scaled($bottomModuleHeight), range: dragRange(range), invertDelta: true)
                        content(of: bottom, at: .bottom).frame(height: size(bottomModuleHeight, in: range))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                Divider().opacity(0.4)
                StatusBar(workspace: workspace)
            }
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            if !right.isEmpty {
                PaneSplitter(axis: .horizontal, value: scaled($rightModuleWidth), range: dragRange(240...540), invertDelta: true)
                content(of: right, at: .right).frame(width: size(rightModuleWidth, in: 240...540))
            }
        }
    }
    private func content(of modules: [BrowserModule], at edge: DockEdge) -> some View {
        let arrangement = edge.side ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return arrangement {
            ForEach(modules, id: \.self) { module in
                switch module {
                case .inspector: InspectorModuleHost(workspace: workspace)
                case .shelf: CollectionShelf(workspace: workspace)
                case .terminal: ShellPanel(session: workspace.shell, directory: workspace.active.tab.url, visible: $workspace.shellVisible)
                }
            }
        }
        .clipped()
    }

    // MARK: - Toolbar
    // Item IDs are stored with each person's customized toolbar. Renaming one would remove it from theirs.

    private var tab: BrowserTab { workspace.active.tab }
    /// The selection in the menus below is read when an item is chosen, so clicking files doesn't rebuild the toolbar.
    private var chosen: [URL] { workspace.active.tab.selected.map(\.url) }

    @ToolbarContentBuilder private var navigationToolbar: some CustomizableToolbarContent {
        ToolbarItem(id: "back", placement: .navigation) {
            Button { tab.back() } label: { ToolbarItemLabel(id: "back", title: "Back", symbol: "chevron.left") }
                .disabled(tab.history.isEmpty).help("Back (⌘[)")
        }
        ToolbarItem(id: "forward", placement: .navigation) {
            Button { tab.forward() } label: { ToolbarItemLabel(id: "forward", title: "Forward", symbol: "chevron.right") }
                .disabled(tab.future.isEmpty).help("Forward (⌘])")
        }
        ToolbarItem(id: "view", placement: .navigation) {
            Menu { ViewMenuItems(workspace: workspace) } label: {
                ToolbarItemLabel(id: "view", title: "View", symbol: "rectangle.split.3x1", showTitleAndIcon: true)
            }
            .help("View, panes and appearance")
        }
    }

    @ToolbarContentBuilder private var actionToolbar: some CustomizableToolbarContent {
        ToolbarItem(id: "dual-pane") {
            ToolbarSplitMenuButton(
                id: "dual-pane",
                title: "Dual Pane",
                symbol: workspace.stackedPanes ? "rectangle.split.1x2" : "rectangle.split.2x1",
                primaryAction: { workspace.dual.toggle() }
            ) { menu in
                menu.add("Two Panes", checked: workspace.dual) { workspace.dual.toggle() }
                menu.addItem(.separator())
                menu.addItem(.sectionHeader(title: "Arrange"))
                menu.add("Side by Side", checked: !workspace.stackedPanes) { workspace.stackedPanes = false }
                menu.add("Stacked", checked: workspace.stackedPanes) { workspace.stackedPanes = true }
            }
            .help("Show one or two panes (⇧⌘D)")
        }
        ToolbarItem(id: "new-folder") {
            Button { workspace.newFolder(in: tab.url, tab: tab) } label: { ToolbarItemLabel(id: "new-folder", title: "New Folder", symbol: "folder.badge.plus") }
                .help("New folder (⇧⌘N)")
        }
        ToolbarItem(id: "copy-path") {
            ToolbarSplitMenuButton(
                id: "copy-path",
                title: "Path",
                symbol: "link",
                primaryAction: { workspace.copyPaths(as: .posix) }
            ) { menu in
                for style in PathCopyFormat.allCases {
                    menu.add(style.rawValue) { workspace.copyPaths(as: style) }
                }
            }
            .help("Copy path (⌥⌘C). Open the menu for other formats.")
        }
        ToolbarItem(id: "quick-look") {
            Button { QuickLook.shared.toggle(workspace) } label: { ToolbarItemLabel(id: "quick-look", title: "Quick Look", symbol: "eye") }
                .disabled(!tab.hasSelection).help("Quick Look (Space)")
        }
        ToolbarItem(id: "trash-delete") {
            ToolbarSplitMenuButton(
                id: "trash-delete",
                title: "Trash",
                symbol: "trash",
                primaryAction: {
                    if tab.hasSelection { workspace.trashSelection() } else { workspace.present(.trash) }
                }
            ) { menu in
                let hasSelection = workspace.active.tab.hasSelection
                menu.add("Move to Trash", enabled: hasSelection) { workspace.trashSelection() }
                menu.add("Delete Immediately…", enabled: hasSelection) { workspace.deleteSelectionPermanently() }
                menu.addItem(.separator())
                menu.add("Open or Empty Trash…") { workspace.present(.trash) }
            }
            .help(tab.hasSelection ? "Move to Trash (⌘⌫)" : "Open the Trash")
        }
        ToolbarItem(id: "file-actions") {
            Button { workspace.showActionsMenu() } label: { ToolbarItemLabel(id: "file-actions", title: "Actions", symbol: "ellipsis.circle") }
                .help("Everything you can do with the selection, or with this folder")
        }
    }

    @ToolbarContentBuilder private var utilityToolbar: some CustomizableToolbarContent {
        ToolbarItem(id: "find") {
            Button { workspace.present(.search) } label: { ToolbarItemLabel(id: "find", title: "Find", symbol: "magnifyingglass") }.help("Find files (⌘F)")
        }
        ToolbarItem(id: "terminal-shelf") {
            Button { workspace.shellVisible.toggle() } label: { ToolbarItemLabel(id: "terminal-shelf", title: "Terminal", symbol: "terminal") }.help("Show or hide the terminal (⌥⌘J)")
        }
        ToolbarItem(id: "tab-sets") {
            Button { workspace.present(.tabSets) } label: { ToolbarItemLabel(id: "tab-sets", title: "Tab Sets", symbol: "rectangle.stack") }.help("Save and restore sets of tabs")
        }
        ToolbarItem(id: "compare") {
            Button { workspace.present(.compareFolders) } label: { ToolbarItemLabel(id: "compare", title: "Sync / Compare", symbol: "arrow.left.arrow.right") }
                .disabled(!workspace.dual).help("Compare or sync the two panes")
        }
        ToolbarItem(id: "tools") {
            Menu { ToolsMenuItems(workspace: workspace) } label: { ToolbarItemLabel(id: "tools", title: "Tools", symbol: "wrench.and.screwdriver") }.help("Git, folder size, duplicates and more")
        }
        ToolbarItem(id: "inspector") {
            Button { workspace.inspector.toggle() } label: { ToolbarItemLabel(id: "inspector", title: "Inspector", symbol: "sidebar.right") }.help("Show or hide the Inspector (⌥⌘I)")
        }
        // Optional items, offered under Customize Toolbar.
        ToolbarItem(id: "view-options") {
            Button { workspace.showingViewOptions.toggle() } label: { ToolbarItemLabel(id: "view-options", title: "View Options", symbol: "slider.horizontal.3") }.help("Text size, icons and columns (⌘J)")
        }.defaultCustomization(.hidden)
        ToolbarItem(id: "queue") {
            Button { workspace.present(.queue) } label: { ToolbarItemLabel(id: "queue", title: "Transfer Queue", symbol: "list.bullet.rectangle") }.help("Running and finished file operations")
        }.defaultCustomization(.hidden)
        ToolbarItem(id: "compress") {
            Button { workspace.present(.archive(ArchiveRequest(urls: chosen, destination: tab.url))) } label: { ToolbarItemLabel(id: "compress", title: "Compress", symbol: "archivebox") }
                .disabled(!tab.hasSelection).help("Compress the selection")
        }.defaultCustomization(.hidden)
        ToolbarItem(id: "size-browser") {
            Button { workspace.present(.analysis(AnalysisRequest(url: tab.url, mode: .size))) } label: { ToolbarItemLabel(id: "size-browser", title: "Folder Size", symbol: "chart.bar") }.help("What takes up space in this folder")
        }.defaultCustomization(.hidden)
    }

    @ToolbarContentBuilder private var conversionToolbar: some CustomizableToolbarContent {
        ToolbarItem(id: "convert-image") {
            Button { workspace.present(.convert(ImageConversionRequest(urls: chosen, destination: tab.url))) } label: { ToolbarItemLabel(id: "convert-image", title: "Convert Image", symbol: "photo.on.rectangle") }
                .disabled(!tab.hasSelection).help("Optimize or convert images (WebP, AVIF, PNG, JPEG, HEIC)")
        }
        ToolbarItem(id: "convert-video") {
            Button { workspace.present(.convertVideo(VideoConversionRequest(urls: chosen, destination: tab.url))) } label: { ToolbarItemLabel(id: "convert-video", title: "Convert Video", symbol: "film") }
                .disabled(!tab.hasSelection).help("Convert videos (MP4, MOV, M4V, WebM, GIF, M4A)")
        }
        ToolbarItem(id: "invisibles") {
            Button { tab.toggleHidden() } label: { ToolbarItemLabel(id: "invisibles", title: "Show Invisibles", symbol: tab.showHidden ? "eye" : "eye.slash") }.help("Show or hide hidden files (⇧⌘.)")
        }.defaultCustomization(.hidden)
        ToolbarItem(id: "palette") {
            Button { workspace.showingPalette = true } label: { ToolbarItemLabel(id: "palette", title: "Jump (⌘K)", symbol: "command") }.help("Jump to a folder or run a command (⌘K)")
        }.defaultCustomization(.hidden)
    }
}

// MARK: - Menus shared with the menu bar

struct ViewMenuItems: View {
    @Bindable var workspace: Workspace
    var body: some View {
        let tab = workspace.active.tab, theme = AppTheme.shared
        Picker("View As", selection: Binding(get: { tab.viewMode }, set: { tab.viewMode = $0 })) {
            ForEach([BrowserViewMode.icons, .list, .columns], id: \.self) { Text("as \($0.rawValue)").tag($0) }
        }.pickerStyle(.inline)
        Button("View Options…") { workspace.showingViewOptions = true }
        Divider()
        Toggle("Two Panes", isOn: $workspace.dual)
        Toggle("Stack Panes", isOn: $workspace.stackedPanes)
        Toggle("Inspector", isOn: $workspace.inspector)
        Toggle("Terminal", isOn: $workspace.shellVisible)
        Toggle("Bookmark Bar", isOn: $workspace.bookmarksVisible).disabled(workspace.bookmarks.items.isEmpty)
        Toggle("Collection Shelf", isOn: $workspace.shelfVisible)
        DockMenu(layout: $workspace.layout)
        Divider()
        Toggle("Show Hidden Files", isOn: Binding(get: { tab.showHidden }, set: { _ in tab.toggleHidden() }))
        Picker("Accent Color", selection: Binding(get: { theme.accent }, set: { theme.accent = $0 })) {
            ForEach(AccentPreset.allCases) { Text($0.rawValue).tag($0) }
        }
        Button("Toolbar Button Colors…") { workspace.present(.toolbarColors) }
    }
}

struct ToolsMenuItems: View {
    let workspace: Workspace
    var body: some View {
        let tab = workspace.active.tab
        Button("Git Status and Diff…") { workspace.present(.git(tab.url)) }
        Button("Compare or Sync Panes…") { workspace.present(.compareFolders) }.disabled(!workspace.dual)
        Button("Folder Size…") { workspace.present(.analysis(AnalysisRequest(url: tab.url, mode: .size))) }
        Button("Find Duplicate Files…") { workspace.present(.analysis(AnalysisRequest(url: tab.url, mode: .duplicates))) }
        Button("Checksums…") { if let file = tab.selected.first(where: { !$0.directory }) { workspace.present(.analysis(AnalysisRequest(url: file.url, mode: .checksum))) } }
            .disabled(!tab.hasSelection)
        Divider()
        Menu("Open Folder In") {
            ForEach(DevAppLauncher.installedEditors()) { app in Button(app.name) { DevAppLauncher.open(tab.url, in: app) } }
            Divider()
            ForEach(DevAppLauncher.installedTerminals()) { app in Button(app.name) { DevAppLauncher.open(tab.url, in: app) } }
        }
        Button("Processes…") { workspace.present(.processes) }
        Button("Transfer Queue…") { workspace.present(.queue) }
        Divider()
        Button("Tab Sets…") { workspace.present(.tabSets) }
        Button("Save Workspace") { workspace.saveWorkspace() }
        Button("Restore Workspace") { workspace.restoreWorkspace() }
    }
}

extension Workspace {
    /// The right-click menu for the selection, or for the folder when nothing is selected.
    func showActionsMenu() {
        let tab = active.tab, items = tab.selected, menu = NSMenu()
        let folder = items.first?.url.deletingLastPathComponent() ?? tab.url
        FileCommands(workspace: self, tab: tab, folder: folder).fill(menu, for: items, rename: items.count == 1 ? { tab.renameRequest = items[0].url.path } : nil)
        menu.popUp(underToolbarItem: "file-actions")
    }
}
extension NSMenu {
    /// Under the button that was clicked, or at the pointer when the button is in the toolbar's overflow menu.
    func popUp(underToolbarItem id: String) {
        let toolbar = NSApp.currentEvent?.window?.toolbar ?? NSApp.mainWindow?.toolbar
        if let button = toolbar?.items.first(where: { $0.itemIdentifier.rawValue == id })?.view, button.window != nil {
            popUp(positioning: nil, at: NSPoint(x: 0, y: button.isFlipped ? button.bounds.maxY + 4 : -4), in: button)
        } else { popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil) }
    }
}

// MARK: - Sheets and messages

private struct SheetContent: View {
    let workspace: Workspace
    let kind: WindowSheet
    var body: some View {
        switch kind {
        case .search: SearchSheet(workspace: workspace, root: workspace.active.tab.url)
        case .queue: TransferQueueSheet(workspace: workspace)
        case .trash: TrashSheet(workspace: workspace)
        case .tabSets: WorkspacePresetsSheet(workspace: workspace)
        case .processes: ProcessViewerSheet()
        case .compareFolders: CompareSheet(workspace: workspace, left: workspace.left.tab.url, right: workspace.right.tab.url)
        case .toolbarColors: ToolbarColorsSheet()
        case .transfer(let request): TransferReviewSheet(workspace: workspace, request: request)
        case .archive(let request): ArchiveReviewSheet(workspace: workspace, request: request)
        case .convert(let request): ImageConversionSheet(workspace: workspace, request: request)
        case .convertVideo(let request): VideoConversionSheet(workspace: workspace, request: request)
        case .edit(let request): TextEditorSheet(workspace: workspace, request: request)
        case .analysis(let request): AnalysisSheet(request: request)
        case .batchRename(let urls): RenameSheet(workspace: workspace, urls: urls)
        case .tags(let urls): TagReviewSheet(workspace: workspace, request: TagRequest(urls: urls))
        case .permissions(let urls): PermissionsReviewSheet(workspace: workspace, request: PermissionsRequest(urls: urls))
        case .openWith(let urls): OpenWithSheet(request: OpenWithRequest(urls: urls))
        case .compareFiles(let a, let b): FileDiffSheet(request: FileCompareRequest(left: a, right: b))
        case .git(let folder): GitStatusSheet(request: GitStatusRequest(directory: folder))
        case .connect(let request): ConnectServerSheet(workspace: workspace, request: request)
        case .favorite(let node, let group, let isNew): FavoriteEditorSheet(store: .shared, initial: node, initialGroupID: group, isNew: isNew)
        }
    }
}

/// Says what went wrong in the title, and what to do about it below.
private struct MessageAlert: ViewModifier {
    @Bindable var workspace: Workspace
    private var parts: (title: String, detail: String) {
        let text = workspace.message ?? ""
        guard let stop = text.range(of: #"[.!?]\s+(?=[A-Z“])"#, options: .regularExpression) else { return (text, "") }
        return (String(text[..<stop.upperBound]).trimmingCharacters(in: .whitespacesAndNewlines), String(text[stop.upperBound...]))
    }
    func body(content: Content) -> some View {
        let parts = parts
        content.alert(parts.title, isPresented: Binding(get: { workspace.message != nil }, set: { if !$0 { workspace.message = nil } })) {
            Button("OK") { workspace.message = nil }
        } message: { Text(parts.detail) }
    }
}

// MARK: - Bookmark bar

private struct BookmarkBar: View {
    let workspace: Workspace
    var body: some View {
        let bookmarks = workspace.bookmarks
        ScrollView(.horizontal) {
            HStack(spacing: zoomed(6)) {
                ForEach(bookmarks.items) { item in
                    let folder = URL(fileURLWithPath: item.path)
                    Button { workspace.visit(folder) } label: {
                        HStack(spacing: zoomed(4)) {
                            FileIcon(url: folder, size: zoomed(13), isDirectory: true)
                            Text(item.name).lineLimit(1)
                        }
                        .padding(.horizontal, zoomed(8))
                        .frame(height: zoomed(22))
                        .skeuoRaised(cornerRadius: 5.5)
                    }
                    .buttonStyle(.press)
                    .help(item.path)
                    .takesFiles(into: folder, workspace)
                    .contextMenu {
                        Button("Open in New Tab") { workspace.visit(folder, in: .newTab) }
                        Button("Rename Bookmark…") { rename(item) }
                        Button("Move Left") { bookmarks.move(item.id, by: -1) }.disabled(bookmarks.items.first?.id == item.id)
                        Button("Move Right") { bookmarks.move(item.id, by: 1) }.disabled(bookmarks.items.last?.id == item.id)
                        Divider()
                        Button("Remove Bookmark", role: .destructive) { bookmarks.remove(item.id) }
                    }
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .font(.ui(11.5))
        .padding(.horizontal, zoomed(10))
        .padding(.vertical, zoomed(3))
        .background(.bar)
        .overlay(alignment: .bottom) { Divider().opacity(0.4) }
    }
    private func rename(_ bookmark: Favorite) {
        let alert = NSAlert(); alert.messageText = "Rename Bookmark"; alert.informativeText = "Only the label changes. The folder keeps its name."
        let field = NSTextField(string: bookmark.name); field.frame = NSRect(x: 0, y: 0, width: 280, height: 24); alert.accessoryView = field
        alert.addButton(withTitle: "Rename"); alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn { workspace.bookmarks.rename(bookmark.id, to: field.stringValue) }
    }
}

// MARK: - Collection shelf

private struct CollectionShelf: View {
    let workspace: Workspace
    @State private var targeted = false
    var body: some View {
        VStack(alignment: .leading, spacing: zoomed(9)) {
            ViewThatFits(in: .horizontal) {
                HStack { title; Spacer(); actions }
                VStack(alignment: .leading) { title; HStack { actions } }
            }
            if workspace.shelf.isEmpty {
                Text("Drag files here to collect them from several folders, then copy or move them together.").font(.ui(11)).foregroundStyle(.secondary).padding(.vertical, 6)
            } else { files }
        }
        .padding(zoomed(10))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.bar)
        .overlay { if targeted { Rectangle().strokeBorder(AppTheme.shared.accentColor, lineWidth: 2) } }
        .dropDestination(for: URL.self) { urls, _ in workspace.stage(urls); return true } isTargeted: { targeted = $0 }
    }
    @ViewBuilder private var title: some View {
        Label("Collection Shelf", systemImage: "tray.2").font(.ui(11, weight: .semibold))
        Text(workspace.shelf.count == 1 ? "1 item" : "\(workspace.shelf.count) items").font(.ui(10)).foregroundStyle(.secondary)
    }
    @ViewBuilder private var actions: some View {
        Group {
            Button("Copy Here") { workspace.drop(workspace.shelf, into: workspace.active.tab.url, move: false) }
            Button("Move Here") { workspace.drop(workspace.shelf, into: workspace.active.tab.url, move: true); workspace.shelf = [] }
            Button("Clear") { workspace.shelf = [] }
        }
        .controlSize(.small)
        .disabled(workspace.shelf.isEmpty)
    }
    private var files: some View {
        ScrollView(.horizontal) {
            HStack {
                ForEach(workspace.shelf, id: \.self) { url in
                    HStack(spacing: zoomed(5)) {
                        FileIcon(url: url, size: zoomed(18), isDirectory: url.hasDirectoryPath)
                        Text(url.lastPathComponent).font(.ui(11.5)).lineLimit(1)
                        Button { workspace.shelf.removeAll { $0 == url } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.press).accessibilityLabel("Remove \(url.lastPathComponent)")
                    }
                    .padding(zoomed(6))
                    .background(.quaternary, in: .rect(cornerRadius: 6))
                    .help(url.path)
                    .onDrag { NSItemProvider(object: url as NSURL) }
                }
            }
        }
    }
}

/// Isolates Inspector's observation of the selection, so selecting files
/// never triggers a full `BrowserWindow` body re-evaluation.
private struct InspectorModuleHost: View {
    let workspace: Workspace
    var body: some View {
        let tab = workspace.active.tab
        InspectorView(
            item: tab.selected.first,
            folderRevision: tab.reloadRevision,
            onEditTags: { workspace.present(.tags([$0])) },
            onEditText: { workspace.present(.edit(TextEditorRequest(url: $0))) },
            onConvertImage: { workspace.present(.convert(ImageConversionRequest(urls: [$0], destination: $0.deletingLastPathComponent()))) },
            onConvertVideo: { workspace.present(.convertVideo(VideoConversionRequest(urls: [$0], destination: $0.deletingLastPathComponent()))) },
            onCopyPath: { workspace.copyPaths(as: $1, urls: [$0]) }
        )
    }
}

/// Deterministic proportional dual-pane container that stays strictly within the window's safe area
/// (avoiding AppKit NSSplitView's habit of tucking panes under the unified macOS toolbar).
private struct DualPaneSplit<First: View, Second: View>: View {
    let stacked: Bool
    @Binding var ratio: Double
    @ViewBuilder let first: () -> First
    @ViewBuilder let second: () -> Second

    private let dividerThickness: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            let total = stacked ? geo.size.height : geo.size.width
            let usable = max(0, total - dividerThickness)
            let minPane: CGFloat = stacked ? 160 : 200
            let minRatio = usable > 0 ? min(0.45, Double(minPane / usable)) : 0.5
            let clamped = min(1 - minRatio, max(minRatio, ratio))
            let firstSize = floor(usable * clamped)
            let secondSize = max(0, usable - firstSize)

            let divider = PaneSplitter(
                axis: stacked ? .vertical : .horizontal,
                value: Binding(
                    get: { Double(firstSize) },
                    set: { newSize in
                        guard usable > 0 else { return }
                        ratio = min(1 - minRatio, max(minRatio, newSize / Double(usable)))
                    }
                ),
                range: Double(usable * minRatio) ... Double(usable * (1 - minRatio)),
                invertDelta: false,
                onDoubleClick: { ratio = 0.5 }
            )

            if stacked {
                VStack(spacing: 0) {
                    first().frame(width: geo.size.width, height: firstSize).clipped()
                    divider
                    second().frame(width: geo.size.width, height: secondSize).clipped()
                }
            } else {
                HStack(spacing: 0) {
                    first().frame(width: firstSize, height: geo.size.height).clipped()
                    divider
                    second().frame(width: secondSize, height: geo.size.height).clipped()
                }
            }
        }
    }
}

/// Deterministic draggable divider that avoids AppKit NSSplitView dynamic-child corruption.
private struct PaneSplitter: View {
    enum Axis { case horizontal, vertical }
    let axis: Axis
    @Binding var value: Double
    let range: ClosedRange<Double>
    let invertDelta: Bool
    var onDoubleClick: (() -> Void)? = nil
    @State private var dragStart: Double?
    @State private var hovering = false

    var body: some View {
        let dragging = dragStart != nil, thickness: CGFloat = dragging ? 2 : 1
        Rectangle()
            .fill(dragging ? AppTheme.shared.accentColor.opacity(0.8) : Color.primary.opacity(hovering ? 0.24 : 0.12))
            .frame(width: axis == .horizontal ? thickness : nil, height: axis == .vertical ? thickness : nil)
            .frame(width: axis == .horizontal ? 6 : nil, height: axis == .vertical ? 6 : nil)
            .frame(maxWidth: axis == .vertical ? .infinity : nil, maxHeight: axis == .horizontal ? .infinity : nil)
            .contentShape(Rectangle())
            .onHover { inside in
                guard inside != hovering else { return }
                hovering = inside
                if inside { (axis == .horizontal ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push() } else { NSCursor.pop() }
            }
            .onTapGesture(count: 2) { onDoubleClick?() }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        if dragStart == nil { dragStart = min(range.upperBound, max(range.lowerBound, value)) }
                        let moved = axis == .horizontal ? drag.translation.width : drag.translation.height
                        value = min(range.upperBound, max(range.lowerBound, (dragStart ?? value) + (invertDelta ? -moved : moved)))
                    }
                    .onEnded { _ in dragStart = nil }
            )
    }
}
