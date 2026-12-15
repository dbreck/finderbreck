import SwiftUI
import AppKit
import Quartz
import FinderBreckCore

private struct FavoriteEditRequest: Identifiable {
    let id = UUID()
    let node: SidebarNode
    let groupID: UUID?
    let isNew: Bool
}

struct BrowserWindow: View {
    @Bindable var workspace: Workspace
    @Bindable private var favoritesStore = FavoritesStore.shared
    @Bindable private var theme = AppTheme.shared

    @State private var toolbarPreview: PreviewTarget?
    @State private var showPresets = false
    @State private var rename = false
    @State private var renameURLs: [URL] = []
    @State private var newFolder = false
    @State private var creatingFile = false
    @State private var folderName = "Untitled Folder"
    @State private var compare = false
    @State private var showQueue = false
    @State private var showSearch = false
    @State private var showProcesses = false
    @State private var showPalette = false
    @State private var showTrash = false
    @State private var favoriteEdit: FavoriteEditRequest?
    @State private var fileCompare: FileCompareRequest?
    @State private var analysis: AnalysisRequest?
    @State private var tags: TagRequest?
    @State private var permissions: PermissionsRequest?
    @State private var openWith: OpenWithRequest?
    @State private var archive: ArchiveRequest?
    @State private var gitStatus: GitStatusRequest?
    @State private var textEditor: TextEditorRequest?
    @State private var imageConversion: ImageConversionRequest?
    @State private var projectContext: FolderProjectContext?

    @AppStorage("layout.sidebarWidth") private var sidebarWidth: Double = 220
    @AppStorage("layout.leftModuleWidth") private var leftModuleWidth: Double = 290
    @AppStorage("layout.rightModuleWidth") private var rightModuleWidth: Double = 310
    @AppStorage("layout.topModuleHeight") private var topModuleHeight: Double = 220
    @AppStorage("layout.bottomModuleHeight") private var bottomModuleHeight: Double = 240

    @ViewBuilder private var browserPanes: some View {
        PaneView(workspace: workspace, pane: workspace.left, isRight: false, onAction: handlePaneAction)
            .frame(minHeight: 180)
        if workspace.dual {
            PaneView(workspace: workspace, pane: workspace.right, isRight: true, onAction: handlePaneAction)
                .frame(minHeight: 180)
        }
    }

    private func visible(_ module: BrowserModule) -> Bool {
        switch module {
        case .inspector: return workspace.inspector
        case .shelf: return workspace.shelfVisible
        case .terminal: return workspace.shellVisible
        }
    }

    private func enabledModules(at edge: DockEdge) -> [BrowserModule] {
        workspace.layout.modules(at: edge).filter(visible)
    }

    @ViewBuilder private func modulesContent(_ edge: DockEdge, enabled: [BrowserModule]) -> some View {
        let arrangement = edge.side ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        arrangement {
            ForEach(enabled, id: \.self) { module in
                switch module {
                case .inspector:
                    InspectorModuleHost(
                        workspace: workspace,
                        onEditTags: { tags = TagRequest(urls: [$0]) },
                        onEditText: { textEditor = TextEditorRequest(url: $0) },
                        onConvertImage: { imageConversion = ImageConversionRequest(urls: [$0], destination: workspace.active.tab.url) },
                        onCopyPath: { url, fmt in workspace.copyPaths(as: fmt, urls: [url]) }
                    )
                case .shelf: shelf
                case .terminal:
                    ShellPanel(session: workspace.shell, directory: workspace.active.tab.url, visible: $workspace.shellVisible)
                }
            }
        }
        .clipped()
    }

    var body: some View {
        let leftMods = enabledModules(at: .left)
        let rightMods = enabledModules(at: .right)
        let topMods = enabledModules(at: .top)
        let bottomMods = enabledModules(at: .bottom)

        HStack(spacing: 0) {
            FavoritesSidebar(
                workspace: workspace,
                store: favoritesStore,
                onEditNode: { node, groupID in
                    if let node {
                        let isNew = favoritesStore.findNode(node.id) == nil
                        favoriteEdit = FavoriteEditRequest(node: node, groupID: groupID, isNew: isNew)
                    }
                },
                onCreateGroup: {
                    favoriteEdit = FavoriteEditRequest(node: .group("New Group", tintHex: "#E63080"), groupID: nil, isNew: true)
                },
                onImportPathFinder: { importPathFinderSidebar() }
            )
            .frame(width: min(340, max(170, sidebarWidth)))
            .clipped()

            PaneSplitter(axis: .horizontal, value: $sidebarWidth, range: 170...340, invertDelta: false)

            if !leftMods.isEmpty {
                modulesContent(.left, enabled: leftMods)
                    .frame(width: min(540, max(240, leftModuleWidth)))
                PaneSplitter(axis: .horizontal, value: $leftModuleWidth, range: 240...540, invertDelta: false)
            }

            VStack(spacing: 0) {
                if workspace.bookmarksVisible { bookmarksBar }
                Divider().opacity(0.4)

                VStack(spacing: 0) {
                    if !topMods.isEmpty {
                        let topRange: ClosedRange<Double> = topMods == [.shelf] ? 80...150 : 140...480
                        modulesContent(.top, enabled: topMods)
                            .frame(height: min(topRange.upperBound, max(topRange.lowerBound, topModuleHeight)))
                        PaneSplitter(axis: .vertical, value: $topModuleHeight, range: topRange, invertDelta: false)
                    }

                    if workspace.dual {
                        if workspace.stackedPanes {
                            VSplitView { browserPanes }
                        } else {
                            HSplitView { browserPanes }
                        }
                    } else {
                        PaneView(workspace: workspace, pane: workspace.left, isRight: false, onAction: handlePaneAction)
                            .frame(minHeight: 180)
                    }

                    if !bottomMods.isEmpty {
                        let bottomRange: ClosedRange<Double> = bottomMods == [.shelf] ? 80...150 : 140...480
                        PaneSplitter(axis: .vertical, value: $bottomModuleHeight, range: bottomRange, invertDelta: true)
                        modulesContent(.bottom, enabled: bottomMods)
                            .frame(height: min(bottomRange.upperBound, max(bottomRange.lowerBound, bottomModuleHeight)))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

                Divider().opacity(0.4)
                statusBar
            }
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            if !rightMods.isEmpty {
                PaneSplitter(axis: .horizontal, value: $rightModuleWidth, range: 240...540, invertDelta: true)
                modulesContent(.right, enabled: rightMods)
                    .frame(width: min(540, max(240, rightModuleWidth)))
            }
        }
        .onChange(of: workspace.snapshot) { workspace.saveSession() }
        .task(id: "\(workspace.active.tab.url.path)|\(workspace.active.tab.reloadRevision)") {
            let dir = workspace.active.tab.url
            let detected = await Task.detached(priority: .utility) { ProjectContextDetector.detect(at: dir) }.value
            guard !Task.isCancelled else { return }
            projectContext = detected
        }
        .onReceive(NotificationCenter.default.publisher(for: .finderBreckOpenFind)) { _ in showSearch = true }
        .onReceive(NotificationCenter.default.publisher(for: .finderBreckOpenPalette)) { _ in showPalette = true }
        .onReceive(NotificationCenter.default.publisher(for: .finderBreckOpenTrash)) { _ in showTrash = true }
        .onReceive(NotificationCenter.default.publisher(for: .finderBreckPinCurrent)) { _ in
            favoriteEdit = FavoriteEditRequest(node: FavoritesStore.suggestedNode(for: workspace.active.tab.url), groupID: nil, isNew: true)
        }
        .toolbar(id: "finderbreck-main-toolbar") {
            navigationToolbar
            actionToolbar
            utilityToolbar
            conversionToolbar
        }
        .alert("FinderBreck", isPresented: Binding(get: { workspace.message != nil }, set: { if !$0 { workspace.message = nil } })) {
            Button("OK") { workspace.message = nil }
        } message: {
            Text(workspace.message ?? "")
        }
        .alert(creatingFile ? "New Empty File" : "New Folder", isPresented: $newFolder) {
            TextField(creatingFile ? "File name" : "Folder name", text: $folderName)
            Button("Cancel", role: .cancel) { }
            Button("Create") {
                if creatingFile { workspace.createFile(folderName) } else { workspace.createFolder(folderName) }
            }
        } message: {
            Text(workspace.active.tab.url.path)
        }
        .onChange(of: workspace.transfers.jobs.filter { $0.finished }.count) {
            workspace.refresh()
            if let job = workspace.transfers.jobs.last(where: { $0.finished }) {
                workspace.operationLog.insert("\(job.label): \(job.completedCount)/\(job.states.count) completed" + (job.states.contains(.failed) ? " · failed, see queue" : ""), at: 0)
            }
        }
        .sheet(isPresented: $showPalette) {
            CommandPaletteSheet(workspace: workspace, favoritesStore: favoritesStore) { cmd in
                switch cmd {
                case .findFiles: showSearch = true
                case .compareFolders: compare = true
                case .gitStatus: gitStatus = GitStatusRequest(directory: workspace.active.tab.url)
                case .convertImages: imageConversion = ImageConversionRequest(urls: workspace.active.tab.selected.map(\.url), destination: workspace.active.tab.url)
                case .batchRename:
                    renameURLs = workspace.active.tab.selected.map(\.url)
                    if !renameURLs.isEmpty { rename = true }
                case .folderSize: analysis = AnalysisRequest(url: workspace.active.tab.url, mode: .size)
                case .duplicates: analysis = AnalysisRequest(url: workspace.active.tab.url, mode: .duplicates)
                case .manageTrash: showTrash = true
                case .pinCurrentFolder:
                    favoriteEdit = FavoriteEditRequest(node: FavoritesStore.suggestedNode(for: workspace.active.tab.url), groupID: nil, isNew: true)
                case .newGroup:
                    favoriteEdit = FavoriteEditRequest(node: .group("New Group", tintHex: "#E63080"), groupID: nil, isNew: true)
                case .importPathFinder: importPathFinderSidebar()
                case .processes: showProcesses = true
                case .tabSets: showPresets = true
                }
            }
        }
        .sheet(item: $favoriteEdit) { req in
            FavoriteEditorSheet(store: favoritesStore, initial: req.node, initialGroupID: req.groupID, isNew: req.isNew)
        }
        .sheet(isPresented: $showTrash) { TrashSheet(workspace: workspace) }
        .sheet(item: $fileCompare) { FileDiffSheet(request: $0) }
        .sheet(isPresented: $showPresets) { WorkspacePresetsSheet(workspace: workspace) }
        .onChange(of: toolbarPreview?.url) { _, newURL in
            if let url = newURL {
                QuickLookWindowController.shared.show(url: url, revision: String(workspace.active.tab.reloadRevision)) {
                    if toolbarPreview?.url == url { toolbarPreview = nil }
                }
            }
        }
        .sheet(item: $workspace.transferReview) { TransferReviewSheet(workspace: workspace, request: $0) }
        .sheet(isPresented: $showQueue) { TransferQueueSheet(queue: workspace.transfers) }
        .sheet(item: $gitStatus) { GitStatusSheet(request: $0) }
        .sheet(item: $textEditor) { TextEditorSheet(workspace: workspace, request: $0) }
        .sheet(item: $imageConversion) { ImageConversionSheet(workspace: workspace, request: $0) }
        .sheet(item: $archive) { ArchiveReviewSheet(workspace: workspace, request: $0) }
        .sheet(item: $tags) { TagReviewSheet(workspace: workspace, request: $0) }
        .sheet(item: $permissions) { PermissionsReviewSheet(workspace: workspace, request: $0) }
        .sheet(item: $openWith) { OpenWithSheet(request: $0) }
        .sheet(item: $analysis) { AnalysisSheet(request: $0) }
        .sheet(isPresented: $showSearch) { SearchSheet(workspace: workspace, root: workspace.active.tab.url) }
        .sheet(isPresented: $showProcesses) { ProcessViewerSheet() }
        .sheet(isPresented: $rename) { RenameSheet(workspace: workspace, urls: renameURLs.isEmpty ? workspace.active.tab.selected.map(\.url) : renameURLs) }
        .sheet(isPresented: $compare) { CompareSheet(workspace: workspace, left: workspace.left.tab.url, right: workspace.right.tab.url) }
    }

    private func handlePaneAction(_ action: PaneAction) {
        switch action {
        case .rename(let item): workspace.renameSingleItem(item)
        case .batchRename(let urls): renameURLs = urls; rename = true
        case .editTags(let urls): tags = TagRequest(urls: urls)
        case .editPermissions(let urls): permissions = PermissionsRequest(urls: urls)
        case .openWith(let urls): openWith = OpenWithRequest(urls: urls)
        case .compress(let urls, let dest): archive = ArchiveRequest(urls: urls, destination: dest)
        case .extract(let urls, let dest): archive = ArchiveRequest(urls: urls, destination: dest, extract: true)
        case .convertImage(let urls, let dest): imageConversion = ImageConversionRequest(urls: urls, destination: dest)
        case .editText(let url): textEditor = TextEditorRequest(url: url)
        case .editHex(let url): textEditor = TextEditorRequest(url: url, hex: true)
        case .pinFolder(let url):
            favoriteEdit = FavoriteEditRequest(node: FavoritesStore.suggestedNode(for: url), groupID: nil, isNew: true)
        case .openTrash: showTrash = true
        case .compareTwoFiles(let a, let b): fileCompare = FileCompareRequest(left: a, right: b)
        }
    }

    private func importPathFinderSidebar() {
        switch favoritesStore.importFromPathFinder() {
        case .success(let count):
            workspace.operationLog.insert("Imported \(count) Path Finder favorites into collapsible groups", at: 0)
        case .failure(let error):
            workspace.message = error.localizedDescription
        }
    }

    // MARK: - Toolbars

    @ToolbarContentBuilder private var navigationToolbar: some CustomizableToolbarContent {
        ToolbarItem(id: "back", placement: .navigation) {
            Button { workspace.active.tab.back() } label: { Label("Back", systemImage: "chevron.left") }
                .disabled(workspace.active.tab.history.isEmpty).help("Back (⌘[)")
        }
        ToolbarItem(id: "forward", placement: .navigation) {
            Button { workspace.active.tab.forward() } label: { Label("Forward", systemImage: "chevron.right") }
                .disabled(workspace.active.tab.future.isEmpty).help("Forward (⌘])")
        }
        ToolbarItem(id: "view", placement: .navigation) {
            Menu {
                ForEach(BrowserViewMode.allCases, id: \.self) { mode in
                    Toggle("as \(mode.rawValue)", isOn: Binding(
                        get: { workspace.active.tab.viewMode == mode },
                        set: { enabled in if enabled { workspace.active.tab.viewMode = mode } }
                    ))
                }
                Divider()
                Toggle("Dual Pane", isOn: $workspace.dual)
                Toggle("Stack Panes Vertically", isOn: $workspace.stackedPanes)
                Toggle("Inspector", isOn: $workspace.inspector)
                Toggle("Embedded Terminal", isOn: $workspace.shellVisible)
                Toggle("Bookmark Bar", isOn: $workspace.bookmarksVisible)
                Toggle("Collection Shelf", isOn: $workspace.shelfVisible)
                DockMenu(layout: $workspace.layout)
                Divider()
                Toggle("Show Invisible Files", isOn: Binding(get: { workspace.active.tab.showHidden }, set: {
                    workspace.active.tab.showHidden = $0; workspace.active.tab.reload()
                }))
                Menu("Accent Color") {
                    ForEach(AccentPreset.allCases) { preset in
                        Button {
                            theme.accent = preset
                        } label: {
                            Text(preset.rawValue + (theme.accent == preset ? " ✓" : ""))
                        }
                    }
                }
            } label: { Label("View", systemImage: "rectangle.split.3x1").labelStyle(.titleAndIcon) }
            .help("View, split layout, and appearance")
        }
    }

    @ToolbarContentBuilder private var actionToolbar: some CustomizableToolbarContent {
        ToolbarItem(id: "dual-pane") {
            Menu {
                Button(workspace.dual ? "Single Pane" : "Dual Pane (Side by Side)") {
                    if workspace.dual { workspace.dual = false }
                    else { workspace.dual = true; workspace.stackedPanes = false }
                }
                Button("Dual Pane (Horizontal)") { workspace.dual = true; workspace.stackedPanes = false }
                Button("Dual Pane (Vertical Stack)") { workspace.dual = true; workspace.stackedPanes = true }
            } label: {
                Label("Dual Pane", systemImage: workspace.stackedPanes ? "rectangle.split.1x2" : "rectangle.split.2x1")
            } primaryAction: {
                workspace.dual.toggle()
            }
            .help("Toggle dual pane (click arrow for horizontal/vertical split)")
        }
        ToolbarItem(id: "new-folder") {
            Button { creatingFile = false; folderName = "Untitled Folder"; newFolder = true } label: {
                Label("New Folder", systemImage: "folder.badge.plus")
            }
            .disabled(workspace.busy)
            .help("Create a new folder")
        }
        ToolbarItem(id: "copy-path") {
            Menu {
                ForEach(PathCopyFormat.allCases) { style in
                    Button(style.rawValue) { workspace.copyPaths(as: style) }
                }
            } label: {
                Label("Path", systemImage: "link")
            } primaryAction: {
                workspace.copyPaths(as: .posix)
            }
            .help("Copy path (click for POSIX, or open menu for any format)")
        }
        ToolbarItem(id: "quick-look") {
            Button {
                toolbarPreview = workspace.active.tab.selected.first.map { PreviewTarget(url: $0.url) }
            } label: {
                Label("Quick Look", systemImage: "eye")
            }
            .disabled(workspace.active.tab.selected.isEmpty)
            .help("Quick Look selection (Space)")
        }
        ToolbarItem(id: "trash-delete") {
            Menu {
                Button("Move Selection to Trash…", role: .destructive) { workspace.trashSelection() }
                    .disabled(workspace.active.tab.selected.isEmpty || workspace.operationBusy)
                Button("Delete Immediately…", role: .destructive) { workspace.deleteSelectionPermanently() }
                    .disabled(workspace.active.tab.selected.isEmpty || workspace.operationBusy)
                Divider()
                Button("Open / Empty Trash…") { showTrash = true }
            } label: {
                Label("Trash", systemImage: "trash")
            } primaryAction: {
                if workspace.active.tab.selected.isEmpty { showTrash = true }
                else { workspace.trashSelection() }
            }
            .help("Move selection to Trash, Delete Immediately, or manage Trash")
        }
        ToolbarItem(id: "file-actions") {
            Menu {
                Button("Copy to Other Pane") { workspace.transfer(workspace.active.tab.selected.map(\.url), to: workspace.other.tab.url, move: false) }.disabled(!workspace.dual)
                Button("Move to Other Pane…") { workspace.confirmMove(workspace.active.tab.selected.map(\.url), to: workspace.other.tab.url) }.disabled(!workspace.dual)
                Button("Duplicate…") { workspace.transferReview = TransferRequest(sources: workspace.active.tab.selected.map(\.url), destination: workspace.active.tab.url, move: false, policy: .keepBoth) }
                if workspace.active.tab.selected.count == 2 && workspace.active.tab.selected.allSatisfy({ !$0.directory }) {
                    Button("Compare 2 Selected Files…") {
                        fileCompare = FileCompareRequest(left: workspace.active.tab.selected[0].url, right: workspace.active.tab.selected[1].url)
                    }
                }
                Divider()
                Button("Create Aliases Here") { workspace.createAliases() }
                Button("Create Aliases in Other Pane") { workspace.createAliases(inOtherPane: true) }.disabled(!workspace.dual)
                Button("Create Symbolic Links in Other Pane") { workspace.createLinks() }.disabled(!workspace.dual)
                Button("Copy Files") { workspace.copyFiles() }
                Divider()
                OpenWithSubmenu(urls: workspace.active.tab.selected.map(\.url)) { workspace.message = $0 }
                Button("Edit Text…") { if let item = workspace.active.tab.selected.first { textEditor = TextEditorRequest(url: item.url) } }
                    .disabled(workspace.active.tab.selected.count != 1 || workspace.active.tab.selected.first?.directory == true)
                Button("Edit Hex…") { if let item = workspace.active.tab.selected.first { textEditor = TextEditorRequest(url: item.url, hex: true) } }
                    .disabled(workspace.active.tab.selected.count != 1 || workspace.active.tab.selected.first?.directory == true)
                Button("Optimize / Convert Images…") { imageConversion = ImageConversionRequest(urls: workspace.active.tab.selected.map(\.url), destination: workspace.active.tab.url) }
                Button("Convert Images to Other Pane…") { imageConversion = ImageConversionRequest(urls: workspace.active.tab.selected.map(\.url), destination: workspace.other.tab.url) }.disabled(!workspace.dual)
                Divider()
                Button("Compress Here…") { archive = ArchiveRequest(urls: workspace.active.tab.selected.map(\.url), destination: workspace.active.tab.url) }
                Button("Compress to Other Pane…") { archive = ArchiveRequest(urls: workspace.active.tab.selected.map(\.url), destination: workspace.other.tab.url) }.disabled(!workspace.dual)
                Button("Create One ZIP Here…") { archive = ArchiveRequest(urls: workspace.active.tab.selected.map(\.url), destination: workspace.active.tab.url, combined: true) }
                Button("Extract Archives Here…") { archive = ArchiveRequest(urls: workspace.active.tab.selected.map(\.url), destination: workspace.active.tab.url, extract: true) }
                Button("Extract Archives to Other Pane…") { archive = ArchiveRequest(urls: workspace.active.tab.selected.map(\.url), destination: workspace.other.tab.url, extract: true) }.disabled(!workspace.dual)
                Divider()
                Button("Edit Tags…") { tags = TagRequest(urls: workspace.active.tab.selected.map(\.url)) }
                Button("Edit Permissions…") { permissions = PermissionsRequest(urls: workspace.active.tab.selected.map(\.url)) }
                Button("Batch Rename…") { renameURLs = workspace.active.tab.selected.map(\.url); rename = true }
            } label: { Label("Actions", systemImage: "ellipsis.circle") }
            .disabled(workspace.active.tab.selection.isEmpty || workspace.operationBusy)
            .help("File actions for current selection")
        }
    }

    @ToolbarContentBuilder private var utilityToolbar: some CustomizableToolbarContent {
        ToolbarItem(id: "find") {
            Button { showSearch = true } label: { Label("Find", systemImage: "magnifyingglass") }
                .help("Find Files (⌘F)")
        }
        ToolbarItem(id: "terminal-shelf") {
            Button { workspace.shellVisible.toggle() } label: { Label("Terminal", systemImage: "terminal") }
                .help("Toggle Embedded Terminal Shelf (⌥⌘J)")
        }
        ToolbarItem(id: "tab-sets") {
            Button { showPresets = true } label: { Label("Tab Sets", systemImage: "rectangle.stack") }
                .help("Save and restore Tab Sets")
        }
        ToolbarItem(id: "compare") {
            Button { compare = true } label: { Label("Sync / Compare", systemImage: "arrow.left.arrow.right") }
                .disabled(!workspace.dual).help("Compare or sync left and right panes")
        }
        ToolbarItem(id: "tools") {
            Menu {
                Button("Command Palette… (⌘K)") { showPalette = true }
                Divider()
                Button("Git Status & Diff…") { gitStatus = GitStatusRequest(directory: workspace.active.tab.url) }
                Button("Folder Size…") { analysis = AnalysisRequest(url: workspace.active.tab.url, mode: .size) }
                Button("Find Duplicate Files…") { analysis = AnalysisRequest(url: workspace.active.tab.url, mode: .duplicates) }
                Button("Checksums…") { if let item = workspace.active.tab.selected.first { analysis = AnalysisRequest(url: item.url, mode: .checksum) } }
                    .disabled(workspace.active.tab.selected.count != 1 || workspace.active.tab.selected.first?.directory == true)
                Button("Processes…") { showProcesses = true }
                Divider()
                Button("Transfer Queue…") { showQueue = true }
                Button("Paste Files…") { workspace.pasteFiles() }
                Button("New Empty File…") { creatingFile = true; folderName = "Untitled.txt"; newFolder = true }
                Divider()
                let editors = DevAppLauncher.installedEditors()
                if !editors.isEmpty {
                    Menu("Open Folder in Editor") {
                        ForEach(editors) { ed in Button(ed.name) { DevAppLauncher.open(workspace.active.tab.url, in: ed) } }
                    }
                }
                Button("Open External Terminal Here", action: workspace.terminal)
                Divider()
                Button("Save Workspace", action: workspace.saveWorkspace)
                Button("Restore Workspace", action: workspace.restoreWorkspace)
            } label: { Label("Tools", systemImage: "wrench.and.screwdriver") }
        }
        ToolbarItem(id: "inspector") {
            Button { workspace.inspector.toggle() } label: { Label("Inspector", systemImage: "sidebar.right") }
                .help("Toggle Inspector (⌥⌘I)")
        }
        // Optional customizable items
        ToolbarItem(id: "queue") {
            Button { showQueue = true } label: { Label("Transfer Queue", systemImage: "list.bullet.rectangle") }
        }.defaultCustomization(.hidden)
        ToolbarItem(id: "compress") {
            Button { archive = ArchiveRequest(urls: workspace.active.tab.selected.map(\.url), destination: workspace.active.tab.url) } label: { Label("Compress", systemImage: "archivebox") }
                .disabled(workspace.active.tab.selection.isEmpty || workspace.operationBusy)
        }.defaultCustomization(.hidden)
        ToolbarItem(id: "size-browser") {
            Button { analysis = AnalysisRequest(url: workspace.active.tab.url, mode: .size) } label: { Label("Folder Size", systemImage: "chart.bar") }
        }.defaultCustomization(.hidden)
        ToolbarItem(id: "invisibles") {
            Button { workspace.active.tab.showHidden.toggle(); workspace.active.tab.reload() } label: { Label("Show Invisibles", systemImage: "eye.slash") }
        }.defaultCustomization(.hidden)
    }

    @ToolbarContentBuilder private var conversionToolbar: some CustomizableToolbarContent {
        ToolbarItem(id: "convert-image") {
            Button {
                imageConversion = ImageConversionRequest(urls: workspace.active.tab.selected.map(\.url), destination: workspace.active.tab.url)
            } label: {
                Label("Convert Image", systemImage: "photo.on.rectangle")
            }
            .disabled(workspace.active.tab.selection.isEmpty || workspace.operationBusy)
            .help("Optimize or convert images (WebP, AVIF, PNG, JPEG, HEIC)")
        }
        ToolbarItem(id: "palette") {
            Button { showPalette = true } label: { Label("Jump (⌘K)", systemImage: "command") }
        }.defaultCustomization(.hidden)
    }

    // MARK: - Bookmark Bar

    private var bookmarksBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(workspace.bookmarks.items) { item in
                        Button {
                            workspace.active.tab.navigate(URL(fileURLWithPath: item.path))
                        } label: {
                            HStack(spacing: 4) {
                                FileIcon(url: URL(fileURLWithPath: item.path), size: 13, isDirectory: true)
                                Text(item.name).lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .skeuoRaised(cornerRadius: 5.5)
                        }
                        .buttonStyle(.plain)
                        .help(item.path)
                        .contextMenu {
                            Button("Open in New Tab") { workspace.active.add(URL(fileURLWithPath: item.path)) }
                            Button("Rename Bookmark…") { renameBookmark(item) }
                            Button("Move Left") { workspace.bookmarks.move(item.id, by: -1) }.disabled(workspace.bookmarks.items.first?.id == item.id)
                            Button("Move Right") { workspace.bookmarks.move(item.id, by: 1) }.disabled(workspace.bookmarks.items.last?.id == item.id)
                            Divider()
                            Button("Remove Bookmark", role: .destructive) { workspace.bookmarks.remove(item.id) }
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .frame(height: 22)

            Button {
                workspace.bookmarks.add(workspace.active.tab.url)
            } label: {
                Image(systemName: "bookmark.badge.plus").font(.system(size: 11))
                    .frame(width: 24, height: 22)
            }
            .buttonStyle(.plain)
            .skeuoRaised(cornerRadius: 5.5)
            .help("Add active folder to the bookmark bar")
        }
        .font(.system(size: 11.5))
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(.bar)
    }

    private func renameBookmark(_ bookmark: Favorite) {
        let alert = NSAlert(); alert.messageText = "Rename Bookmark"; alert.informativeText = "Only the bookmark label changes."
        let field = NSTextField(string: bookmark.name); field.frame = NSRect(x: 0, y: 0, width: 280, height: 24); alert.accessoryView = field
        alert.addButton(withTitle: "Save"); alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { workspace.bookmarks.rename(bookmark.id, to: field.stringValue) }
    }

    // MARK: - Optional Collection Shelf (hidden by default)

    private var shelf: some View {
        VStack(alignment: .leading, spacing: 9) {
            ViewThatFits(in: .horizontal) {
                HStack { shelfTitle; Spacer(); shelfActions }
                VStack(alignment: .leading) { shelfTitle; HStack { shelfActions } }
            }
            shelfContents
        }
        .padding(10)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .dropDestination(for: URL.self) { urls, _ in workspace.stage(urls); return true }
    }

    @ViewBuilder private var shelfTitle: some View {
        Label("Collection Shelf", systemImage: "tray.2").font(.subheadline.weight(.semibold))
        Text("\(workspace.shelf.count) items").font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder private var shelfActions: some View {
        Button("Copy Here") { workspace.transfer(workspace.shelf, to: workspace.active.tab.url, move: false) }.disabled(workspace.shelf.isEmpty || workspace.operationBusy)
        Button("Move Here…") { workspace.confirmMove(workspace.shelf, to: workspace.active.tab.url) }.disabled(workspace.shelf.isEmpty || workspace.operationBusy)
        Button("Clear") { workspace.shelf = [] }.disabled(workspace.shelf.isEmpty)
    }

    @ViewBuilder private var shelfContents: some View {
        if workspace.shelf.isEmpty {
            Text("Drag files here to stage across folders.").font(.caption).foregroundStyle(.secondary).padding(.vertical, 6)
        } else {
            ScrollView(.horizontal) {
                HStack {
                    ForEach(workspace.shelf, id: \.self) { url in
                        HStack {
                            FileIcon(url: url, size: 18)
                            Text(url.lastPathComponent).lineLimit(1)
                            Button { workspace.shelf.removeAll { $0 == url } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
                        }
                        .padding(6).background(.quaternary, in: .rect(cornerRadius: 6)).help(url.path).onDrag { NSItemProvider(object: url as NSURL) }
                    }
                }
            }
        }
    }

    // MARK: - Context-Aware Status Bar

    private var statusBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                SkeuoStatusLED(color: workspace.busy ? .orange : .green)
                Text(workspace.busy ? "Working…" : (projectContext?.diskFreeLabel ?? "Ready"))
            }

            if let git = projectContext?.git {
                Button {
                    gitStatus = GitStatusRequest(directory: git.root)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.branch").font(.system(size: 10))
                        Text(git.branch).lineLimit(1)
                        if git.changedCount > 0 {
                            Text("\(git.changedCount)")
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 4)
                                .background(theme.accentColor.opacity(0.25), in: .rect(cornerRadius: 3))
                                .foregroundStyle(theme.accentColor)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .skeuoRaised(cornerRadius: 5)
                }
                .buttonStyle(.plain)
                .help("Open Git Status & Diff for \(git.root.lastPathComponent)")
            }

            if let wp = projectContext?.wordpress {
                Menu {
                    ForEach(wp.quickJumps, id: \.url) { jump in
                        Button(jump.label) { workspace.active.tab.navigate(jump.url) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "globe").font(.system(size: 10)).foregroundStyle(theme.accentColor)
                        Text("WP · \(wp.siteName)").lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .skeuoRaised(cornerRadius: 5)
                .help("WordPress quick jump")
            }

            Spacer()

            if let last = workspace.operationLog.first {
                Text(last).lineLimit(1).truncationMode(.tail).foregroundStyle(.secondary)
                    .help(workspace.operationLog.joined(separator: "\n"))
            }

            Button { showPalette = true } label: {
                Text("⌘K")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .skeuoKeycap()
            }
            .buttonStyle(.plain)
            .help("Open Command Palette (⌘K)")

            Button(action: workspace.refresh) {
                Image(systemName: "arrow.clockwise").font(.system(size: 10.5))
                    .frame(width: 22, height: 20)
            }
            .buttonStyle(.plain)
            .skeuoRaised(cornerRadius: 5)
            .help("Refresh all folders (⌘R)")
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.bar)
    }
}

struct QuickPreview: NSViewRepresentable {
    let url: URL
    let revision: String
    final class Coordinator { var revision: String? }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> QLPreviewView { QLPreviewView(frame: .zero, style: .normal)! }
    func updateNSView(_ view: QLPreviewView, context: Context) {
        if (view.previewItem as? NSURL) != url as NSURL { view.previewItem = url as NSURL }
        else if context.coordinator.revision != revision { view.refreshPreviewItem() }
        context.coordinator.revision = revision
    }
    static func dismantleNSView(_ view: QLPreviewView, coordinator: Coordinator) { view.previewItem = nil }
}

/// Isolates Inspector's observation of `workspace.active.tab.selected` so selecting files
/// never triggers a full `BrowserWindow` body re-evaluation.
private struct InspectorModuleHost: View {
    let workspace: Workspace
    let onEditTags: (URL) -> Void
    let onEditText: (URL) -> Void
    let onConvertImage: (URL) -> Void
    let onCopyPath: (URL, PathCopyFormat) -> Void

    var body: some View {
        InspectorView(
            item: workspace.active.tab.selected.first,
            folderRevision: workspace.active.tab.reloadRevision,
            onEditTags: onEditTags,
            onEditText: onEditText,
            onConvertImage: onConvertImage,
            onCopyPath: onCopyPath
        )
    }
}

/// Deterministic draggable divider that avoids AppKit NSSplitView dynamic-child corruption.
private struct PaneSplitter: View {
    enum Axis { case horizontal, vertical }
    let axis: Axis
    @Binding var value: Double
    let range: ClosedRange<Double>
    let invertDelta: Bool
    @Bindable private var theme = AppTheme.shared
    @State private var dragStart: Double?
    @State private var hovering = false

    var body: some View {
        ZStack {
            Rectangle()
                .fill(dragStart != nil ? theme.accentColor.opacity(0.8) : Color.primary.opacity(hovering ? 0.24 : 0.12))
                .frame(
                    width: axis == .horizontal ? (dragStart != nil ? 2 : 1) : nil,
                    height: axis == .vertical ? (dragStart != nil ? 2 : 1) : nil
                )
        }
        .frame(
            width: axis == .horizontal ? 6 : nil,
            height: axis == .vertical ? 6 : nil
        )
        .frame(
            maxWidth: axis == .vertical ? .infinity : nil,
            maxHeight: axis == .horizontal ? .infinity : nil
        )
        .contentShape(Rectangle())
        .onHover { isHovering in
            if isHovering && !hovering {
                hovering = true
                (axis == .horizontal ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push()
            } else if !isHovering && hovering {
                hovering = false
                NSCursor.pop()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    if dragStart == nil { dragStart = value }
                    let raw = axis == .horizontal ? drag.translation.width : drag.translation.height
                    let delta = invertDelta ? -raw : raw
                    let proposed = (dragStart ?? value) + delta
                    value = min(range.upperBound, max(range.lowerBound, proposed))
                }
                .onEnded { drag in
                    let raw = axis == .horizontal ? drag.translation.width : drag.translation.height
                    let delta = invertDelta ? -raw : raw
                    let proposed = (dragStart ?? value) + delta
                    value = min(range.upperBound, max(range.lowerBound, proposed))
                    dragStart = nil
                }
        )
    }
}
