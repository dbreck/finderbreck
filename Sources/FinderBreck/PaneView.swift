import SwiftUI
import AppKit
import FinderBreckCore

struct PaneView: View {
    @Bindable var workspace: Workspace
    @Bindable var pane: BrowserPane
    let isRight: Bool
    var onAction: ((PaneAction) -> Void)?
    @Bindable private var theme = AppTheme.shared
    @Environment(\.colorScheme) private var scheme
    @State private var path = ""
    @State private var editingPath = false
    @State private var quickLook: URL?
    @FocusState private var pathFieldFocused: Bool

    private var active: Bool { workspace.activeRight == isRight || !workspace.dual }
    private var isViewingTrash: Bool {
        pane.tab.url.standardizedFileURL.path == FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").standardizedFileURL.path
    }

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            breadcrumbBar
            if isViewingTrash {
                trashBanner
            }
            Rectangle().fill(SkeuoTokens.bottomSeam(scheme)).frame(height: 1)
            PaneContents(workspace: workspace, tab: pane.tab, activate: activate, quickLook: $quickLook, onAction: onAction)
            paneFooter
        }
        .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .onAppear { path = pane.tab.url.path }
        .onChange(of: pane.tab.url) { path = pane.tab.url.path; editingPath = false }
        .onChange(of: pane.activeID) { path = pane.tab.url.path; editingPath = false }
        .onReceive(NotificationCenter.default.publisher(for: .finderBreckFocusPath)) { _ in
            guard active else { return }
            path = pane.tab.url.path
            editingPath = true
            pathFieldFocused = true
        }
        .onChange(of: quickLook) { _, newURL in
            if let url = newURL {
                QuickLookWindowController.shared.show(url: url, revision: String(pane.tab.reloadRevision)) {
                    if quickLook == url { quickLook = nil }
                }
            } else {
                QuickLookWindowController.shared.close()
            }
        }
        .onChange(of: pane.tab.selection) { _, newSelection in
            guard quickLook != nil else { return }
            if let first = newSelection.first {
                quickLook = first
                QuickLookWindowController.shared.updateIfVisible(url: first, revision: String(pane.tab.reloadRevision))
            }
        }
        .onChange(of: pane.tab.reloadRevision) {
            guard let url = quickLook else { return }
            QuickLookWindowController.shared.updateIfVisible(url: url, revision: String(pane.tab.reloadRevision))
        }
    }

    private var tabBar: some View {
        HStack(alignment: .bottom, spacing: 6) {
            ScrollView(.horizontal) {
                HStack(alignment: .bottom, spacing: -6) {
                    ForEach(pane.tabs) { tab in
                        let isCurrent = tab.id == pane.activeID
                        physicalTab(tab: tab, isCurrent: isCurrent)
                            .zIndex(isCurrent ? 2 : 1)
                    }
                }
                .padding(.horizontal, 6)
            }
            .scrollIndicators(.hidden)

            Button {
                activate()
                pane.add()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 22)
            }
            .buttonStyle(.plain)
            .skeuoRaised(cornerRadius: 5.5)
            .padding(.trailing, 8)
            .padding(.bottom, 5)
            .help("New tab (⌘T)")
        }
        .padding(.top, 6)
        .background {
            ZStack(alignment: .bottom) {
                LinearGradient(
                    colors: [SkeuoTokens.troughTop(scheme), SkeuoTokens.troughBottom(scheme)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                // Recessed top inner shadow inside the tab trough
                VStack {
                    LinearGradient(colors: [Color.black.opacity(scheme == .dark ? 0.55 : 0.16), .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 4)
                    Spacer()
                }
                // Crisp bottom seam under inactive tabs (bridged over by the active physical tab)
                Rectangle()
                    .fill(SkeuoTokens.bottomSeam(scheme))
                    .frame(height: 1)
            }
        }
    }

    @ViewBuilder
    private func physicalTab(tab: BrowserTab, isCurrent: Bool) -> some View {
        HStack(spacing: 6) {
            Button {
                activate()
                pane.activeID = tab.id
            } label: {
                HStack(spacing: 5) {
                    FileIcon(url: tab.url, size: 13.5, isDirectory: true)
                        .shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.15), radius: 1, y: 0.5)
                    Text(tab.url.lastPathComponent.isEmpty ? "Macintosh HD" : tab.url.lastPathComponent)
                        .font(.system(size: 11.5, weight: isCurrent ? .semibold : .medium))
                        .foregroundStyle(isCurrent ? .primary : .secondary)
                        .shadow(color: isCurrent ? (scheme == .dark ? .black.opacity(0.6) : .white.opacity(0.8)) : .clear, radius: 0.5, y: scheme == .dark ? -0.5 : 0.5)
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if pane.tabs.count > 1 {
                Button {
                    pane.close(tab.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(isCurrent ? .secondary : .tertiary)
                        .frame(width: 14, height: 14)
                        .background(
                            Circle()
                                .fill(Color.primary.opacity(isCurrent ? 0.08 : 0.04))
                        )
                }
                .buttonStyle(.plain)
                .help("Close tab")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .padding(.top, isCurrent ? 7 : 5.5)
        .padding(.bottom, isCurrent ? 6.5 : 5)
        .background {
            ZStack(alignment: .top) {
                if isCurrent {
                    // Active physical folder tab: seamlessly merges into breadcrumb deck below
                    PhysicalTabShape(topRadius: 8, flare: 7)
                        .fill(
                            LinearGradient(
                                colors: [
                                    SkeuoTokens.raisedTop(scheme),
                                    SkeuoTokens.deckTop(scheme)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .shadow(color: Color.black.opacity(scheme == .dark ? 0.55 : 0.18), radius: 3.5, x: 0, y: -1)

                    // Top glowing accent crown strip for the active pane's current tab
                    if active {
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [theme.accentColor, theme.accentColor.opacity(0.75)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(height: 2.5)
                            .padding(.horizontal, 16)
                            .padding(.top, 1.5)
                            .shadow(color: theme.accentColor.opacity(0.65), radius: 3, y: 0.5)
                    }

                    // Specular top-left-right rim (bottom left open to fuse into deck!)
                    PhysicalTabTopRim(topRadius: 8, flare: 7)
                        .stroke(
                            LinearGradient(
                                colors: [SkeuoTokens.topSpecular(scheme), Color.white.opacity(scheme == .dark ? 0.05 : 0.3)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1
                        )
                } else {
                    // Inactive physical tab seated in the dark recessed trough
                    PhysicalTabShape(topRadius: 7, flare: 6)
                        .fill(
                            LinearGradient(
                                colors: [SkeuoTokens.inactiveTabTop(scheme), SkeuoTokens.inactiveTabBottom(scheme)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    PhysicalTabTopRim(topRadius: 7, flare: 6)
                        .stroke(Color.white.opacity(scheme == .dark ? 0.06 : 0.45), lineWidth: 0.8)
                    // Subtle bottom shadow line so inactive tab stays behind the deck seam
                    VStack {
                        Spacer()
                        Rectangle()
                            .fill(SkeuoTokens.bottomSeam(scheme))
                            .frame(height: 1)
                            .padding(.horizontal, 5)
                    }
                }
            }
        }
        .help(tab.url.path)
        .contextMenu {
            Button("Duplicate Tab") { activate(); pane.add(tab.url) }
            Button("Pin Folder to Favorites…") { onAction?(.pinFolder(tab.url)) }
            Button("Copy Folder Path") { workspace.copyPaths(as: .posix, urls: [tab.url]) }
            Divider()
            Button("Close Tab") { pane.close(tab.id) }.disabled(pane.tabs.count <= 1)
            Button("Close Other Tabs") {
                pane.tabs.removeAll { $0.id != tab.id }
                pane.activeID = tab.id
            }.disabled(pane.tabs.count <= 1)
        }
    }

    private var breadcrumbBar: some View {
        HStack(spacing: 8) {
            SkeuoNavRocker(
                canGoBack: !pane.tab.history.isEmpty,
                canGoForward: !pane.tab.future.isEmpty,
                onBack: { activate(); pane.tab.back() },
                onForward: { activate(); pane.tab.forward() }
            )

            if editingPath {
                HStack(spacing: 6) {
                    TextField("Go to folder…", text: $path)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5, design: .monospaced))
                        .focused($pathFieldFocused)
                        .onSubmit {
                            let expanded = (path as NSString).expandingTildeInPath
                            activate()
                            pane.tab.navigate(URL(fileURLWithPath: expanded))
                            editingPath = false
                        }
                        .onExitCommand { editingPath = false; path = pane.tab.url.path }
                    Button("Go") {
                        let expanded = (path as NSString).expandingTildeInPath
                        activate()
                        pane.tab.navigate(URL(fileURLWithPath: expanded))
                        editingPath = false
                    }.controlSize(.mini).buttonStyle(.borderedProminent)
                    Button { editingPath = false; path = pane.tab.url.path } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }.buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .skeuoRecessed(cornerRadius: 6)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(spacing: 2) {
                            ForEach(Array(ancestors.enumerated()), id: \.element) { idx, url in
                                let isLast = idx == ancestors.count - 1
                                HStack(spacing: 1) {
                                    Button {
                                        activate()
                                        pane.tab.navigate(url)
                                    } label: {
                                        HStack(spacing: 4) {
                                            if idx == 0 {
                                                Image(systemName: "internaldrive").font(.system(size: 10))
                                            }
                                            Text(url.path == "/" ? "Macintosh HD" : url.lastPathComponent)
                                                .font(.system(size: 11.5, weight: isLast ? .semibold : .medium))
                                                .lineLimit(1)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3.5)
                                        .foregroundStyle(isLast ? .white : .primary.opacity(0.9))
                                        .shadow(color: isLast ? .black.opacity(0.4) : .clear, radius: 0.5, y: -0.5)
                                        .modifier(BreadcrumbCapStyle(isLast: isLast, accent: theme.accentColor))
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button("Open in New Tab") { activate(); pane.add(url) }
                                        Button("Pin to Favorites…") { onAction?(.pinFolder(url)) }
                                        Button("Copy POSIX Path") { workspace.copyPaths(as: .posix, urls: [url]) }
                                        Button("Copy Tilde Path") { workspace.copyPaths(as: .tilde, urls: [url]) }
                                    }

                                    if !isLast {
                                        SiblingFolderChevron(directory: url) { chosen in
                                            activate()
                                            pane.tab.navigate(chosen)
                                        }
                                    }
                                }
                                .id(url)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: pane.tab.url) {
                        proxy.scrollTo(pane.tab.url, anchor: .trailing)
                    }
                }
                .onTapGesture(count: 2) {
                    path = pane.tab.url.path
                    editingPath = true
                    pathFieldFocused = true
                }
            }

            Button {
                path = pane.tab.url.path
                editingPath.toggle()
                if editingPath { pathFieldFocused = true }
            } label: {
                Image(systemName: editingPath ? "list.bullet.indent" : "pencil.line")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 22)
            }
            .buttonStyle(.plain)
            .skeuoRaised(cornerRadius: 6, pressed: editingPath)
            .help("Type a path directly (⇧⌘G)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background {
            LinearGradient(
                colors: [SkeuoTokens.deckTop(scheme), SkeuoTokens.deckBottom(scheme)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private var trashBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "trash.fill").foregroundStyle(.red)
            Text("Viewing Trash").font(.caption.weight(.semibold))
            Spacer()
            Button("Manage / Empty Trash…") { onAction?(.openTrash) }
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.red.opacity(0.12))
    }

    private var paneFooter: some View {
        HStack(spacing: 8) {
            Text("\(pane.tab.visible.count) \(pane.tab.visible.count == 1 ? "item" : "items")")
            if !pane.tab.selection.isEmpty {
                let totalBytes = pane.tab.selected.filter { !$0.directory }.reduce(Int64(0)) { $0 + $1.size }
                Text("· \(pane.tab.selection.count) selected" + (totalBytes > 0 ? " (\(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)))" : ""))
                    .foregroundStyle(.primary.opacity(0.8))
            }
            Spacer()
            if pane.tab.loading { ProgressView().controlSize(.mini) }
            if workspace.dual && active {
                Text("ACTIVE")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(0.8)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(theme.accentColor.opacity(0.18), in: .rect(cornerRadius: 4))
                    .foregroundStyle(theme.accentColor)
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.bar)
    }

    private var ancestors: [URL] {
        var result: [URL] = []
        var cursor = pane.tab.url
        while cursor.path != "/" && result.count < 30 {
            result.insert(cursor, at: 0)
            cursor.deleteLastPathComponent()
        }
        result.insert(URL(fileURLWithPath: "/"), at: 0)
        return result
    }

    private func activate() { workspace.activeRight = isRight }
}

private struct SiblingFolderChevron: View {
    let directory: URL
    let onSelect: (URL) -> Void
    @State private var subfolders: [URL] = []

    var body: some View {
        Menu {
            if subfolders.isEmpty {
                Text("No subfolders")
            } else {
                ForEach(subfolders, id: \.self) { folder in
                    Button {
                        onSelect(folder)
                    } label: {
                        Label(folder.lastPathComponent, systemImage: "folder")
                    }
                }
            }
        } label: {
            Image(systemName: "chevron.right")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.tertiary)
                .frame(width: 14, height: 18)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onAppear { loadSubfolders() }
    }

    private func loadSubfolders() {
        let dir = directory
        Task.detached(priority: .utility) {
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            let dirs = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                .prefix(40)
            await MainActor.run { subfolders = Array(dirs) }
        }
    }
}

enum PaneAction {
    case rename(BrowserItem)
    case batchRename([URL])
    case editTags([URL])
    case editPermissions([URL])
    case openWith([URL])
    case compress([URL], URL)
    case extract([URL], URL)
    case convertImage([URL], URL)
    case editText(URL)
    case editHex(URL)
    case pinFolder(URL)
    case openTrash
    case compareTwoFiles(URL, URL)
}

extension Notification.Name {
    static let finderBreckFocusPath = Notification.Name("FinderBreck.FocusPath")
    static let finderBreckFocusFilter = Notification.Name("FinderBreck.FocusFilter")
}

struct PreviewTarget: Identifiable { let url: URL; var id: URL { url } }

struct PaneContents: View {
    @Bindable var workspace: Workspace
    @Bindable var tab: BrowserTab
    let activate: () -> Void
    @Binding var quickLook: URL?
    var onAction: ((PaneAction) -> Void)?
    @Bindable private var theme = AppTheme.shared
    @FocusState private var filterFocused: Bool
    @State private var editingIconURL: URL?
    @State private var lastIconSelectedURL: URL?
    @State private var lastIconSelectedAt: Date = .distantPast
    @State private var pendingIconRenameTask: Task<Void, Never>?

    private func userSetting<Value>(_ keyPath: ReferenceWritableKeyPath<BrowserTab, Value>) -> Binding<Value> {
        Binding(get: { tab[keyPath: keyPath] }, set: { activate(); tab[keyPath: keyPath] = $0 })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "line.3.horizontal.decrease").font(.system(size: 10.5)).foregroundStyle(.secondary)
                    TextField("Filter folder…", text: $tab.filter)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .focused($filterFocused)
                        .onChange(of: tab.filter) { activate() }
                    if !tab.filter.isEmpty {
                        Button { tab.filter = "" } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(.secondary)
                        }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .skeuoRecessed(cornerRadius: 6.5)

                Menu {
                    Picker("Sort by", selection: userSetting(\.sort)) {
                        ForEach(BrowserSort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("Ascending", isOn: userSetting(\.ascending))
                    Divider()
                    Toggle("Folders First", isOn: userSetting(\.foldersFirst))
                    Toggle("Group List by Kind", isOn: userSetting(\.groupListByKind))
                    Toggle("Show Hidden Files", isOn: Binding(get: { tab.showHidden }, set: { activate(); tab.showHidden = $0; tab.reload() }))
                    if tab.viewMode == .list {
                        Divider()
                        Menu("List Columns") {
                            ForEach(ListColumnID.allCases) { col in
                                Toggle(col.rawValue, isOn: Binding(
                                    get: { theme.isListColumnVisible(col) },
                                    set: { _ in theme.toggleListColumn(col) }
                                ))
                            }
                            Divider()
                            Button("Reset Default Columns") { theme.visibleListColumns = ListColumnID.defaults }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down").font(.system(size: 10, weight: .semibold))
                        Text(tab.sort.rawValue).font(.system(size: 11, weight: .medium))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .skeuoRaised(cornerRadius: 6)

                SkeuoViewSwitcher(selection: $tab.viewMode, accent: theme.accentColor) {
                    activate()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(.bar)

            if tab.viewMode == .columns {
                ColumnBrowserView(workspace: workspace, tab: tab, activate: activate, quickLook: $quickLook, onAction: onAction)
                    .id(tab.id)
            } else if let error = tab.error {
                ContentUnavailableView {
                    Label("Cannot Open Folder", systemImage: "folder.badge.questionmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try Again") { tab.reload() }
                }
                .frame(maxHeight: .infinity)
            } else if tab.visible.isEmpty && !tab.loading {
                ContentUnavailableView(
                    tab.filter.isEmpty ? "This folder is empty" : "No matching files",
                    systemImage: "folder",
                    description: Text(tab.filter.isEmpty ? "Drag files here or create a new folder." : "Try a different filter.")
                )
                .frame(maxHeight: .infinity)
            } else if tab.viewMode == .list {
                fileList
            } else {
                iconGrid
            }
        }
        .onChange(of: tab.selection) { activate() }
        .onReceive(NotificationCenter.default.publisher(for: .finderBreckFocusFilter)) { _ in
            if workspace.active.tab.id == tab.id { filterFocused = true }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return false }
            activate(); workspace.transfer(urls, to: tab.url, move: false); return true
        }
    }

    private var fileList: some View {
        NativeFileList(
            items: tab.visible,
            grouped: tab.groupListByKind,
            foldersFirst: tab.foldersFirst,
            rowHeight: theme.density.rowHeight,
            visibleColumns: theme.visibleListColumns,
            onToggleColumn: { theme.toggleListColumn($0) },
            onResetColumns: { theme.visibleListColumns = ListColumnID.defaults },
            selection: $tab.selection,
            sort: $tab.sort,
            ascending: $tab.ascending,
            activate: activate,
            open: workspace.open,
            preview: { quickLook = $0 },
            collect: workspace.stage,
            transfer: { workspace.transfer($0, to: workspace.other.tab.url, move: false) },
            moveTransfer: { workspace.confirmMove($0, to: workspace.other.tab.url) },
            receive: { workspace.transfer($0, to: tab.url, move: false) },
            copyPath: { urls, format in workspace.copyPaths(as: format, urls: urls) },
            rename: { item in workspace.renameSingleItem(item) },
            commitRename: { item, newName in workspace.performRename(item: item, to: newName) },
            duplicate: { urls in workspace.transferReview = TransferRequest(sources: urls, destination: tab.url, move: false, policy: .keepBoth) },
            trash: { workspace.trashSelection() },
            deletePermanent: { workspace.deleteSelectionPermanently() },
            pinFolder: { url in onAction?(.pinFolder(url)) },
            openWith: { urls in onAction?(.openWith(urls)) },
            editTags: { urls in onAction?(.editTags(urls)) },
            compress: { urls in onAction?(.compress(urls, tab.url)) },
            compareTwo: { a, b in onAction?(.compareTwoFiles(a, b)) },
            pasteHere: { workspace.pasteFilesSmart() },
            canTransfer: workspace.dual && !workspace.operationBusy
        )
    }

    private var iconGrid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 14) {
                ForEach(tab.visible) { item in
                    let isSelected = tab.selection.contains(item.url)
                    let isEditing = editingIconURL == item.url
                    VStack(spacing: 6) {
                        FileIcon(url: item.url, size: 54, isDirectory: item.directory)
                        if isEditing {
                            InlineRenameField(
                                initialName: item.name,
                                isDirectory: item.directory,
                                alignment: .center,
                                fontSize: 11.5,
                                onCommit: { newName in
                                    editingIconURL = nil
                                    workspace.performRename(item: item, to: newName)
                                },
                                onCancel: {
                                    editingIconURL = nil
                                }
                            )
                            .frame(height: 22)
                        } else {
                            HStack(spacing: 4) {
                                TagDotsView(colors: item.tagColors, dotSize: 6)
                                Text(item.name)
                                    .font(.system(size: 11.5))
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(8)
                    .background(isSelected ? theme.accentColor.opacity(0.24) : .clear, in: .rect(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(isSelected ? theme.accentColor.opacity(0.7) : .clear, lineWidth: 1)
                    )
                    .onTapGesture(count: 2) {
                        pendingIconRenameTask?.cancel()
                        pendingIconRenameTask = nil
                        guard editingIconURL != item.url else { return }
                        activate(); workspace.open(item)
                    }
                    .onTapGesture {
                        activate()
                        let flags = NSEvent.modifierFlags
                        if flags.contains(.command) {
                            pendingIconRenameTask?.cancel()
                            editingIconURL = nil
                            if tab.selection.contains(item.url) { tab.selection.remove(item.url) } else { tab.selection.insert(item.url) }
                        } else if tab.selection == [item.url] && lastIconSelectedURL == item.url && Date().timeIntervalSince(lastIconSelectedAt) >= 0.35 && editingIconURL == nil {
                            pendingIconRenameTask?.cancel()
                            pendingIconRenameTask = Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(380))
                                guard !Task.isCancelled, tab.selection == [item.url] else { return }
                                editingIconURL = item.url
                            }
                        } else {
                            pendingIconRenameTask?.cancel()
                            if editingIconURL != item.url { editingIconURL = nil }
                            tab.selection = [item.url]
                            lastIconSelectedURL = item.url
                            lastIconSelectedAt = Date()
                        }
                    }
                    .onDrag { NSItemProvider(object: item.url as NSURL) }
                    .contextMenu {
                        itemContextMenu(for: item)
                    }
                    .accessibilityLabel(item.name)
                }
            }
            .padding(14)
        }
        .onChange(of: tab.selection) { _, newSelection in
            if let editing = editingIconURL, newSelection != [editing] {
                editingIconURL = nil
            }
            if newSelection.count != 1 {
                pendingIconRenameTask?.cancel()
                lastIconSelectedURL = nil
            }
        }
    }

    @ViewBuilder
    private func itemContextMenu(for item: BrowserItem) -> some View {
        let targets = tab.selection.contains(item.url) ? tab.selected : [item]
        let urls = targets.map(\.url)
        Button("Open") { activate(); for t in targets { workspace.open(t) } }
        OpenWithSubmenu(urls: urls) { workspace.message = $0 }
        Button("Quick Look") { quickLook = item.url }
        Divider()
        Menu("Copy Path") {
            ForEach(PathCopyFormat.allCases) { style in
                Button(style.rawValue) { workspace.copyPaths(as: style, urls: urls) }
            }
        }
        if item.directory {
            Button("Open in New Tab") { activate(); workspace.active.add(item.url) }
            Button("Pin to Favorites…") { onAction?(.pinFolder(item.url)) }
        }
        Divider()
        if targets.count == 1 {
            Button("Rename…") {
                if tab.viewMode == .icons {
                    tab.selection = [item.url]
                    editingIconURL = item.url
                } else {
                    workspace.renameSingleItem(item)
                }
            }
        } else {
            Button("Batch Rename (\(targets.count))…") { onAction?(.batchRename(urls)) }
        }
        if targets.count == 2 && targets.allSatisfy({ !$0.directory }) {
            Button("Compare Selected Files…") { onAction?(.compareTwoFiles(targets[0].url, targets[1].url)) }
        }
        Button("Copy") { workspace.copyFiles(urls: urls) }
        Button("Cut") { workspace.cutFiles(urls: urls) }
        Button("Paste Here") { workspace.pasteFilesSmart() }
        Button("Duplicate…") { workspace.transferReview = TransferRequest(sources: urls, destination: tab.url, move: false, policy: .keepBoth) }
        if workspace.dual {
            Button("Copy to Other Pane") { workspace.transfer(urls, to: workspace.other.tab.url, move: false) }
            Button("Move to Other Pane…") { workspace.confirmMove(urls, to: workspace.other.tab.url) }
        }
        Button("Edit Tags…") { onAction?(.editTags(urls)) }
        Button("Compress Here…") { onAction?(.compress(urls, tab.url)) }
        Button("Convert Images…") { onAction?(.convertImage(urls, tab.url)) }
        Divider()
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting(urls) }
        Divider()
        Button("Move to Trash…", role: .destructive) { tab.selection = Set(urls); workspace.trashSelection() }
        Button("Delete Immediately…", role: .destructive) { tab.selection = Set(urls); workspace.deleteSelectionPermanently() }
    }
}
