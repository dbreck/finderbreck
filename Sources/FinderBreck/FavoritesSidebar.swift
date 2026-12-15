import SwiftUI
import AppKit
import Observation
import SQLite3
import UniformTypeIdentifiers

enum SidebarIconMode: Codable, Equatable, Hashable {
    case auto
    case imageFile(String)
    case symbol(String)
    case emoji(String)
}

struct SidebarNode: Identifiable, Codable, Equatable, Hashable {
    var id = UUID()
    var name: String
    /// Nil for a virtual collapsible group; non-nil for a folder favorite.
    var path: String?
    var iconMode: SidebarIconMode = .auto
    var badgeSymbol: String? = nil
    var tintHex: String? = nil
    var isCollapsed: Bool = false
    var children: [SidebarNode] = []

    var isGroup: Bool { path == nil }

    static func group(_ name: String, iconMode: SidebarIconMode = .auto, tintHex: String? = nil, children: [SidebarNode] = []) -> SidebarNode {
        SidebarNode(name: name, path: nil, iconMode: iconMode, tintHex: tintHex, isCollapsed: false, children: children)
    }

    static func folder(_ name: String, path: String, iconMode: SidebarIconMode = .auto, badgeSymbol: String? = nil, tintHex: String? = nil) -> SidebarNode {
        SidebarNode(name: name, path: path, iconMode: iconMode, badgeSymbol: badgeSymbol, tintHex: tintHex)
    }
}

@Observable @MainActor final class FavoritesStore {
    static let shared = FavoritesStore(preferences: .standard)
    var nodes: [SidebarNode] = []
    var recentCollapsed = false
    var devicesCollapsed = false
    @ObservationIgnored private let preferences: UserDefaults
    private static let storageKey = "sidebarFavoritesV2"

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        if let data = preferences.data(forKey: Self.storageKey),
           let saved = try? JSONDecoder().decode([SidebarNode].self, from: data) {
            nodes = saved
        } else if let legacyData = preferences.data(forKey: "favorites"),
                  let legacy = try? JSONDecoder().decode([Favorite].self, from: legacyData),
                  !legacy.isEmpty {
            nodes = legacy.map { SidebarNode.folder($0.name, path: $0.path) }
            save()
        } else {
            nodes = Self.defaultNodes()
            save()
        }
    }

    static func defaultNodes() -> [SidebarNode] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            .folder("Home", path: home.path, iconMode: .symbol("house.fill")),
            .folder("Desktop", path: home.appendingPathComponent("Desktop").path),
            .folder("Downloads", path: home.appendingPathComponent("Downloads").path),
            .folder("Documents", path: home.appendingPathComponent("Documents").path),
            .folder("Applications", path: "/Applications"),
            .group("Projects", tintHex: "#E63080", children: [
                .folder("Applications · projects", path: home.appendingPathComponent("Applications").path),
                .folder("Sites", path: home.appendingPathComponent("Sites").path)
            ])
        ]
    }

    var allFolderFavorites: [SidebarNode] {
        var result: [SidebarNode] = []
        for node in nodes {
            if node.isGroup { result.append(contentsOf: node.children.filter { !$0.isGroup }) }
            else { result.append(node) }
        }
        return result
    }

    var groups: [SidebarNode] { nodes.filter(\.isGroup) }

    func save() {
        if let data = try? JSONEncoder().encode(nodes) {
            preferences.set(data, forKey: Self.storageKey)
        }
    }

    func addFolder(_ node: SidebarNode, toGroup groupID: UUID? = nil) {
        if let groupID, let idx = nodes.firstIndex(where: { $0.id == groupID && $0.isGroup }) {
            nodes[idx].children.append(node)
            nodes[idx].isCollapsed = false
        } else {
            nodes.append(node)
        }
        save()
    }

    func addGroup(named name: String, tintHex: String? = nil) -> UUID {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let group = SidebarNode.group(trimmed.isEmpty ? "Group" : trimmed, tintHex: tintHex)
        nodes.append(group)
        save()
        return group.id
    }

    func toggleCollapse(_ groupID: UUID) {
        guard let idx = nodes.firstIndex(where: { $0.id == groupID && $0.isGroup }) else { return }
        nodes[idx].isCollapsed.toggle()
        save()
    }

    func update(_ updated: SidebarNode, targetGroupID: UUID?) {
        // Find and remove existing instance
        let wasTopLevelGroup = updated.isGroup
        if wasTopLevelGroup {
            if let idx = nodes.firstIndex(where: { $0.id == updated.id }) {
                var copy = updated
                copy.children = nodes[idx].children
                copy.isCollapsed = nodes[idx].isCollapsed
                nodes[idx] = copy
                save()
            }
            return
        }
        // Check current group
        let currentGroupID = groupContaining(updated.id)
        if currentGroupID == targetGroupID {
            if let gid = currentGroupID, let gIdx = nodes.firstIndex(where: { $0.id == gid }),
               let cIdx = nodes[gIdx].children.firstIndex(where: { $0.id == updated.id }) {
                nodes[gIdx].children[cIdx] = updated
            } else if let idx = nodes.firstIndex(where: { $0.id == updated.id }) {
                nodes[idx] = updated
            }
        } else {
            remove(updated.id)
            addFolder(updated, toGroup: targetGroupID)
        }
        save()
    }

    func groupContaining(_ id: UUID) -> UUID? {
        for node in nodes where node.isGroup {
            if node.children.contains(where: { $0.id == id }) { return node.id }
        }
        return nil
    }

    func remove(_ id: UUID) {
        nodes.removeAll { $0.id == id }
        for idx in nodes.indices where nodes[idx].isGroup {
            nodes[idx].children.removeAll { $0.id == id }
        }
        save()
    }

    func moveTopLevel(_ id: UUID, by offset: Int) {
        guard let idx = nodes.firstIndex(where: { $0.id == id }) else { return }
        let target = idx + offset
        guard nodes.indices.contains(target) else { return }
        nodes.swapAt(idx, target)
        save()
    }

    func moveChild(_ id: UUID, inGroup groupID: UUID, by offset: Int) {
        guard let gIdx = nodes.firstIndex(where: { $0.id == groupID }),
              let cIdx = nodes[gIdx].children.firstIndex(where: { $0.id == id }) else { return }
        let target = cIdx + offset
        guard nodes[gIdx].children.indices.contains(target) else { return }
        nodes[gIdx].children.swapAt(cIdx, target)
        save()
    }

    func moveNode(_ id: UUID, toGroup groupID: UUID?) {
        guard let found = findNode(id), !found.isGroup else { return }
        remove(id)
        addFolder(found, toGroup: groupID)
    }

    func reorderDrag(draggedID: UUID, onto targetID: UUID) {
        guard draggedID != targetID else { return }
        guard let dragged = findNode(draggedID) else { return }

        // If dragging a group onto a top-level item/group, swap order
        if dragged.isGroup {
            guard let from = nodes.firstIndex(where: { $0.id == draggedID }),
                  let to = nodes.firstIndex(where: { $0.id == targetID }) else { return }
            let moved = nodes.remove(at: from)
            nodes.insert(moved, at: to)
            save()
            return
        }

        // If dropping a folder favorite onto a group header, move into that group
        if let gIdx = nodes.firstIndex(where: { $0.id == targetID && $0.isGroup }) {
            remove(draggedID)
            nodes[gIdx].children.append(dragged)
            nodes[gIdx].isCollapsed = false
            save()
            return
        }

        // If target is inside a group, insert before target inside that group
        for gIdx in nodes.indices where nodes[gIdx].isGroup {
            if let to = nodes[gIdx].children.firstIndex(where: { $0.id == targetID }) {
                remove(draggedID)
                let adjustedTo = min(to, nodes[gIdx].children.count)
                nodes[gIdx].children.insert(dragged, at: adjustedTo)
                save()
                return
            }
        }

        // Otherwise target is top-level
        if let to = nodes.firstIndex(where: { $0.id == targetID }) {
            remove(draggedID)
            let adjustedTo = min(to, nodes.count)
            nodes.insert(dragged, at: adjustedTo)
            save()
        }
    }

    func findNode(_ id: UUID) -> SidebarNode? {
        for node in nodes {
            if node.id == id { return node }
            if let child = node.children.first(where: { $0.id == id }) { return child }
        }
        return nil
    }

    /// Smart suggestion when pinning a folder: detects Local WP theme folders (`~/Sites/<site>/app/public/wp-content/themes/salient-child`)
    /// and automatically proposes `<Site> · Theme`, a paintbrush badge, and searches for the site's favicon/logo.
    static func suggestedNode(for url: URL) -> SidebarNode {
        let std = url.standardizedFileURL
        let path = std.path
        let comps = std.pathComponents
        if let sitesIdx = comps.firstIndex(of: "Sites"),
           comps.indices.contains(sitesIdx + 1),
           path.contains("/wp-content/themes/") {
            let siteFolder = comps[sitesIdx + 1]
            let pretty = siteFolder
                .replacingOccurrences(of: "-", with: " ")
                .replacingOccurrences(of: "_", with: " ")
                .split(separator: " ")
                .map { $0.prefix(1).uppercased() + $0.dropFirst() }
                .joined(separator: " ")
            return SidebarNode.folder("\(pretty) · Theme", path: path, iconMode: .auto, badgeSymbol: "paintbrush.fill")
        }
        let name = path == "/" ? "Macintosh HD" : std.lastPathComponent
        return SidebarNode.folder(name, path: path)
    }

    /// Imports Danny's Path Finder favorites from its SQLite settings database (read-only)
    /// and organizes known section headers (`Applications · projects`, `Clients`, `Sites`) into collapsible groups.
    func importFromPathFinder() -> Result<Int, Error> {
        let result = PathFinderImporter.loadNodes()
        if case .success(let imported) = result, !imported.isEmpty {
            nodes = imported
            save()
            return .success(imported.reduce(0) { $0 + ($1.isGroup ? $1.children.count : 1) })
        }
        return result.map { $0.count }
    }
}

enum PathFinderImporter {
    static func loadNodes() -> Result<[SidebarNode], Error> {
        let fm = FileManager.default
        let settingsDir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Path Finder/Settings")
        guard let files = try? fm.contentsOfDirectory(at: settingsDir, includingPropertiesForKeys: nil) else {
            return .failure(NSError(domain: "FinderBreck.Import", code: 1, userInfo: [NSLocalizedDescriptionKey: "Path Finder settings folder not found."]))
        }
        let candidates = files.filter { url in
            let name = url.lastPathComponent
            return name.hasPrefix("settings") && !name.hasSuffix("-wal") && !name.hasSuffix("-shm") && Int(name.dropFirst("settings".count)) != nil
        }.sorted {
            (Int($0.lastPathComponent.dropFirst("settings".count)) ?? 0) > (Int($1.lastPathComponent.dropFirst("settings".count)) ?? 0)
        }
        guard let dbURL = candidates.first else {
            return .failure(NSError(domain: "FinderBreck.Import", code: 2, userInfo: [NSLocalizedDescriptionKey: "No Path Finder settings database found."]))
        }

        var db: OpaquePointer?
        let openURI = "file:\(dbURL.path)?mode=ro"
        guard sqlite3_open_v2(openURI, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK, let db else {
            return .failure(NSError(domain: "FinderBreck.Import", code: 3, userInfo: [NSLocalizedDescriptionKey: "Could not open Path Finder database read-only."]))
        }
        defer { sqlite3_close(db) }

        var stmt: OpaquePointer?
        let query = "SELECT ZFAVORITES FROM ZPFSETTINGS WHERE ZFAVORITES IS NOT NULL ORDER BY length(ZFAVORITES) DESC LIMIT 1"
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return .failure(NSError(domain: "FinderBreck.Import", code: 4, userInfo: [NSLocalizedDescriptionKey: "Could not query Path Finder favorites."]))
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 0) else {
            return .failure(NSError(domain: "FinderBreck.Import", code: 5, userInfo: [NSLocalizedDescriptionKey: "No Path Finder favorites blob found."]))
        }
        let length = Int(sqlite3_column_bytes(stmt, 0))
        let blob = Data(bytes: bytes, count: length)

        guard let unarchived = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSArray.self, NSData.self], from: blob) as? [Data] else {
            return .failure(NSError(domain: "FinderBreck.Import", code: 6, userInfo: [NSLocalizedDescriptionKey: "Could not decode Path Finder bookmarks."]))
        }

        var rawEntries: [(name: String, path: String, resolvedPath: String)] = []
        for bookmark in unarchived {
            // Preserve symlink display names (e.g. ~/Documents/Path Finder Shortcuts/Gracewater · Theme)
            let values = URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: bookmark)
            let rawPath = values?.path
            var stale = false
            let resolved = (try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale))?.path
            guard let finalPath = rawPath ?? resolved else { continue }
            guard fm.fileExists(atPath: resolved ?? finalPath) else { continue }
            let displayName = URL(fileURLWithPath: finalPath).lastPathComponent
            let targetPath = resolved ?? finalPath
            rawEntries.append((displayName.isEmpty ? "Macintosh HD" : displayName, finalPath, targetPath))
        }

        // Convert flat list into clean top-level + collapsible manual groups matching Danny's sections
        let sectionTriggers: [String: (groupName: String, tint: String)] = [
            "Applications · projects": ("Projects", "#E63080"),
            "Clients": ("Clients", "#38BDF8"),
            "Sites": ("Sites & Themes", "#34D399")
        ]
        let bottomTriggers: Set<String> = ["DB", "Resources"]

        var result: [SidebarNode] = []
        var activeGroup: SidebarNode? = nil

        func flushGroup() {
            if let g = activeGroup {
                result.append(g)
                activeGroup = nil
            }
        }

        for entry in rawEntries {
            let badge: String? = entry.name.contains("· Theme") ? "paintbrush.fill" : nil
            // Keep target path for navigation, use rawPath for symlink icon lookup if needed;
            // NSWorkspace resolves target folder's Icon\r automatically when given targetPath!
            let node = SidebarNode.folder(entry.name, path: entry.resolvedPath, iconMode: .auto, badgeSymbol: badge)

            if let trigger = sectionTriggers[entry.name] {
                flushGroup()
                activeGroup = SidebarNode.group(trigger.groupName, tintHex: trigger.tint, children: [node])
            } else if bottomTriggers.contains(entry.name) {
                flushGroup()
                result.append(node)
            } else if activeGroup != nil {
                activeGroup?.children.append(node)
            } else {
                result.append(node)
            }
        }
        flushGroup()
        return .success(result)
    }
}

struct MountedVolume: Identifiable, Hashable {
    var id: String { url.path }
    let url: URL
    let name: String
    let isEjectable: Bool
    let isNetwork: Bool
}

@MainActor
func loadMountedVolumes() -> [MountedVolume] {
    let keys: [URLResourceKey] = [.volumeNameKey, .volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsLocalKey]
    let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
    return urls.compactMap { url in
        let values = try? url.resourceValues(forKeys: Set(keys))
        let name = values?.volumeName ?? url.lastPathComponent
        let ejectable = (values?.volumeIsEjectable == true) || (values?.volumeIsRemovable == true) || (values?.volumeIsLocal == false)
        let network = values?.volumeIsLocal == false
        return MountedVolume(url: url, name: name, isEjectable: ejectable, isNetwork: network)
    }
}

struct FavoritesSidebar: View {
    @Bindable var workspace: Workspace
    @Bindable var store: FavoritesStore
    var onEditNode: (SidebarNode?, UUID?) -> Void
    var onCreateGroup: () -> Void
    var onImportPathFinder: () -> Void
    @Bindable private var theme = AppTheme.shared
    @Environment(\.colorScheme) private var scheme
    @State private var volumes: [MountedVolume] = []
    @State private var draggedID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(spacing: 8) {
                Text("Sidebar")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button {
                        onEditNode(FavoritesStore.suggestedNode(for: workspace.active.tab.url), nil)
                    } label: { Label("Pin Current Folder…", systemImage: "pin") }
                    Button(action: onCreateGroup) {
                        Label("New Collapsible Group…", systemImage: "folder.badge.plus")
                    }
                    Divider()
                    Button(action: onImportPathFinder) {
                        Label("Import Path Finder Sidebar", systemImage: "square.and.arrow.down")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 20)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .skeuoRaised(cornerRadius: 5.5)
                .help("Add favorite, group, or import from Path Finder")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(store.nodes) { node in
                        if node.isGroup {
                            groupSection(node)
                        } else {
                            favoriteRow(node, groupID: nil)
                        }
                    }

                    // Recent Folders
                    if !workspace.recentFolders.isEmpty {
                        sectionHeader(title: "Recent Folders", isCollapsed: store.recentCollapsed) {
                            withAnimation(.easeInOut(duration: 0.15)) { store.recentCollapsed.toggle() }
                        }
                        if !store.recentCollapsed {
                            ForEach(workspace.recentFolders.prefix(8), id: \.self) { url in
                                recentRow(url)
                            }
                        }
                    }

                    // Devices & Network Volumes
                    sectionHeader(title: "Devices", isCollapsed: store.devicesCollapsed) {
                        withAnimation(.easeInOut(duration: 0.15)) { store.devicesCollapsed.toggle() }
                    }
                    if !store.devicesCollapsed {
                        ForEach(volumes) { vol in
                            deviceRow(vol)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.hidden)
        }
        .background(SkeuoTokens.sidebarChassis(scheme))
        .overlay(alignment: .trailing) {
            Rectangle().fill(SkeuoTokens.bottomSeam(scheme)).frame(width: 1)
        }
        .onAppear { volumes = loadMountedVolumes() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in volumes = loadMountedVolumes() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in volumes = loadMountedVolumes() }
    }

    @ViewBuilder
    private func groupSection(_ group: SidebarNode) -> some View {
        let tint = group.tintHex.flatMap(Color.init(hex:)) ?? .secondary
        HStack(spacing: 5) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    store.toggleCollapse(group.id)
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: group.isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(tint.opacity(0.85))
                        .frame(width: 10)
                    if group.iconMode != .auto {
                        SidebarNodeIcon(node: group, size: 14)
                    } else if group.tintHex != nil {
                        Circle().fill(tint).frame(width: 6, height: 6)
                    }
                    Text(group.name)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    if group.isCollapsed && !group.children.isEmpty {
                        Text("\(group.children.count)")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 6)
        .padding(.top, 9)
        .padding(.bottom, 3)
        .draggable(group.id.uuidString)
        .dropDestination(for: String.self) { strings, _ in
            guard let raw = strings.first, let uuid = UUID(uuidString: raw) else { return false }
            store.reorderDrag(draggedID: uuid, onto: group.id)
            return true
        }
        .dropDestination(for: URL.self) { urls, _ in
            let dirs = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            guard !dirs.isEmpty else { return false }
            for dir in dirs { store.addFolder(FavoritesStore.suggestedNode(for: dir), toGroup: group.id) }
            return true
        }
        .contextMenu {
            Button("Pin Current Folder into “\(group.name)”…") {
                onEditNode(FavoritesStore.suggestedNode(for: workspace.active.tab.url), group.id)
            }
            Button("Edit Group…") { onEditNode(group, nil) }
            Divider()
            Button("Move Group Up") { store.moveTopLevel(group.id, by: -1) }
            Button("Move Group Down") { store.moveTopLevel(group.id, by: 1) }
            Divider()
            Button("Delete Group", role: .destructive) { store.remove(group.id) }
        }

        if !group.isCollapsed {
            ForEach(group.children) { child in
                favoriteRow(child, groupID: group.id)
                    .padding(.leading, 8)
            }
        }
    }

    @ViewBuilder
    private func favoriteRow(_ item: SidebarNode, groupID: UUID?) -> some View {
        let targetURL = item.path.map { URL(fileURLWithPath: $0) }
        let isActive = targetURL?.standardizedFileURL.path == workspace.active.tab.url.standardizedFileURL.path

        Button {
            if let targetURL {
                workspace.active.tab.navigate(targetURL)
            }
        } label: {
            HStack(spacing: 8) {
                SidebarNodeIcon(node: item, size: 17)
                Text(item.name)
                    .font(.system(size: 12.5, weight: isActive ? .semibold : .regular))
                    .foregroundStyle(isActive ? .white : .primary)
                    .shadow(color: isActive ? .black.opacity(0.45) : .clear, radius: 0.5, y: -0.5)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if let hex = item.tintHex, let dot = Color(hex: hex) {
                    Circle()
                        .fill(dot)
                        .overlay(Circle().stroke(.white.opacity(0.35), lineWidth: 0.5))
                        .frame(width: 6.5, height: 6.5)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .modifier(SidebarRowHighlight(isActive: isActive, accent: theme.accentColor))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(item.path ?? item.name)
        .draggable(item.id.uuidString)
        .dropDestination(for: String.self) { strings, _ in
            guard let raw = strings.first, let uuid = UUID(uuidString: raw) else { return false }
            store.reorderDrag(draggedID: uuid, onto: item.id)
            return true
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let targetURL, !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return false }
            workspace.transfer(urls, to: targetURL, move: false)
            return true
        }
        .contextMenu {
            if let targetURL {
                Button("Open in New Tab") { workspace.active.add(targetURL) }
                Button("Open in Other Pane") {
                    if !workspace.dual { workspace.dual = true }
                    workspace.other.tab.navigate(targetURL)
                }
                Button("Copy Path") { workspace.copyPaths(as: .posix, urls: [targetURL]) }
                Divider()
            }
            Button("Customize Icon, Label & Color…") { onEditNode(item, groupID) }
            Menu("Move to Group") {
                Button("Top Level") { store.moveNode(item.id, toGroup: nil) }
                    .disabled(groupID == nil)
                if !store.groups.isEmpty { Divider() }
                ForEach(store.groups) { g in
                    Button(g.name) { store.moveNode(item.id, toGroup: g.id) }
                        .disabled(groupID == g.id)
                }
            }
            Button("Move Up") {
                if let groupID { store.moveChild(item.id, inGroup: groupID, by: -1) }
                else { store.moveTopLevel(item.id, by: -1) }
            }
            Button("Move Down") {
                if let groupID { store.moveChild(item.id, inGroup: groupID, by: 1) }
                else { store.moveTopLevel(item.id, by: 1) }
            }
            Divider()
            Button("Remove from Favorites", role: .destructive) { store.remove(item.id) }
        }
    }

    private func recentRow(_ url: URL) -> some View {
        let isActive = url.standardizedFileURL.path == workspace.active.tab.url.standardizedFileURL.path
        return Button {
            workspace.active.tab.navigate(url)
        } label: {
            HStack(spacing: 8) {
                FileIcon(url: url, size: 15, isDirectory: true)
                Text(url.lastPathComponent)
                    .font(.system(size: 12))
                    .foregroundStyle(isActive ? .white : .secondary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(isActive ? theme.accentColor.opacity(0.85) : .clear, in: .rect(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(url.path)
        .contextMenu {
            Button("Open in New Tab") { workspace.active.add(url) }
            Button("Pin to Favorites…") { onEditNode(FavoritesStore.suggestedNode(for: url), nil) }
        }
    }

    private func deviceRow(_ volume: MountedVolume) -> some View {
        let isActive = volume.url.standardizedFileURL.path == workspace.active.tab.url.standardizedFileURL.path
        return HStack(spacing: 6) {
            Button {
                workspace.active.tab.navigate(volume.url)
            } label: {
                HStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: volume.url.path))
                        .resizable().scaledToFit().frame(width: 17, height: 17)
                    Text(volume.name)
                        .font(.system(size: 12.5, weight: isActive ? .semibold : .regular))
                        .foregroundStyle(isActive ? .white : .primary)
                        .lineLimit(1)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if volume.isEjectable {
                Button {
                    do {
                        try NSWorkspace.shared.unmountAndEjectDevice(at: volume.url)
                        volumes = loadMountedVolumes()
                    } catch {
                        workspace.message = "Could not eject \(volume.name): \(error.localizedDescription)"
                    }
                } label: {
                    Image(systemName: "eject.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(isActive ? .white.opacity(0.85) : .secondary)
                }
                .buttonStyle(.plain)
                .help("Eject \(volume.name)")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4.5)
        .modifier(SidebarRowHighlight(isActive: isActive, accent: theme.accentColor))
        .help(volume.url.path)
    }

    private func sectionHeader(title: String, isCollapsed: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.tertiary)
                    .frame(width: 10)
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
                Spacer()
            }
            .padding(.horizontal, 6)
            .padding(.top, 12)
            .padding(.bottom, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SidebarNodeIcon: View {
    let node: SidebarNode
    let size: CGFloat
    @Bindable private var theme = AppTheme.shared

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            mainIcon
                .frame(width: size, height: size)
            if let badge = node.badgeSymbol, !badge.isEmpty {
                Image(systemName: badge)
                    .font(.system(size: size * 0.48, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(1.5)
                    .background(Circle().fill(theme.accentColor))
                    .offset(x: 2, y: 2)
            }
        }
        .frame(width: size, height: size)
    }

    @ViewBuilder
    private var mainIcon: some View {
        switch node.iconMode {
        case .auto:
            if let path = node.path {
                Image(nsImage: theme.icon(for: URL(fileURLWithPath: path), isDirectory: true))
                    .resizable().scaledToFit()
            } else {
                Image(systemName: "folder.fill")
                    .font(.system(size: size * 0.8))
                    .foregroundStyle(node.tintHex.flatMap(Color.init(hex:)) ?? theme.accentColor)
            }
        case .imageFile(let imgPath):
            if let img = NSImage(contentsOfFile: imgPath) {
                Image(nsImage: img).resizable().scaledToFit().clipShape(.rect(cornerRadius: 3))
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        case .symbol(let symbol):
            Image(systemName: symbol)
                .font(.system(size: size * 0.8))
                .foregroundStyle(node.tintHex.flatMap(Color.init(hex:)) ?? theme.accentColor)
        case .emoji(let emoji):
            Text(emoji).font(.system(size: size * 0.85))
        }
    }
}

struct FavoriteEditorSheet: View {
    let store: FavoritesStore
    let initial: SidebarNode
    let initialGroupID: UUID?
    let isNew: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var path: String
    @State private var isGroup: Bool
    @State private var iconChoice: Int // 0 = auto, 1 = symbol, 2 = emoji, 3 = image
    @State private var symbolName: String
    @State private var emojiText: String
    @State private var imagePath: String
    @State private var badgeSymbol: String
    @State private var tintHex: String
    @State private var selectedGroupID: UUID?

    private static let symbolChoices = [
        "folder.fill", "house.fill", "star.fill", "globe", "paintbrush.fill",
        "hammer.fill", "terminal.fill", "chevron.left.forwardslash.chevron.right",
        "photo.fill", "doc.text.fill", "archivebox.fill", "tray.full.fill",
        "externaldrive.fill", "building.2.fill", "briefcase.fill", "sparkles"
    ]
    private static let badgeChoices: [(String, String)] = [
        ("None", ""),
        ("Theme", "paintbrush.fill"),
        ("Code", "chevron.left.forwardslash.chevron.right"),
        ("Build", "hammer.fill"),
        ("Plugin", "powerplug.fill"),
        ("Globe", "globe"),
        ("Star", "star.fill")
    ]
    private static let colorChoices: [(String, String)] = [
        ("None", ""),
        ("Magenta", "#E63080"),
        ("Crimson", "#EF4444"),
        ("Orange", "#F97316"),
        ("Amber", "#F59E0B"),
        ("Emerald", "#10B981"),
        ("Cyan", "#06B6D4"),
        ("Blue", "#3B82F6"),
        ("Violet", "#8B5CF6")
    ]

    init(store: FavoritesStore, initial: SidebarNode, initialGroupID: UUID?, isNew: Bool) {
        self.store = store; self.initial = initial; self.initialGroupID = initialGroupID; self.isNew = isNew
        _name = State(initialValue: initial.name)
        _path = State(initialValue: initial.path ?? "")
        _isGroup = State(initialValue: initial.isGroup)
        switch initial.iconMode {
        case .auto: _iconChoice = State(initialValue: 0); _symbolName = State(initialValue: "folder.fill"); _emojiText = State(initialValue: "📁"); _imagePath = State(initialValue: "")
        case .symbol(let s): _iconChoice = State(initialValue: 1); _symbolName = State(initialValue: s); _emojiText = State(initialValue: "📁"); _imagePath = State(initialValue: "")
        case .emoji(let e): _iconChoice = State(initialValue: 2); _symbolName = State(initialValue: "folder.fill"); _emojiText = State(initialValue: e); _imagePath = State(initialValue: "")
        case .imageFile(let p): _iconChoice = State(initialValue: 3); _symbolName = State(initialValue: "folder.fill"); _emojiText = State(initialValue: "📁"); _imagePath = State(initialValue: p)
        }
        _badgeSymbol = State(initialValue: initial.badgeSymbol ?? "")
        _tintHex = State(initialValue: initial.tintHex ?? "")
        _selectedGroupID = State(initialValue: initialGroupID)
    }

    private var previewNode: SidebarNode {
        let mode: SidebarIconMode
        switch iconChoice {
        case 1: mode = .symbol(symbolName)
        case 2: mode = .emoji(emojiText.isEmpty ? "📁" : String(emojiText.prefix(2)))
        case 3: mode = .imageFile(imagePath)
        default: mode = .auto
        }
        return SidebarNode(
            id: initial.id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled" : name.trimmingCharacters(in: .whitespacesAndNewlines),
            path: isGroup ? nil : path,
            iconMode: mode,
            badgeSymbol: badgeSymbol.isEmpty ? nil : badgeSymbol,
            tintHex: tintHex.isEmpty ? nil : tintHex,
            isCollapsed: initial.isCollapsed,
            children: initial.children
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                SidebarNodeIcon(node: previewNode, size: 28)
                    .padding(6)
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
                VStack(alignment: .leading) {
                    Text(isGroup ? (isNew ? "New Collapsible Group" : "Edit Group") : (isNew ? "Pin Folder to Favorites" : "Customize Favorite"))
                        .font(.title3.bold())
                    Text(isGroup ? "A collapsible sidebar heading not tied to any folder." : "Deep-link any folder with your own name, icon, badge, and color.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Form {
                TextField("Display Label", text: $name)
                if !isGroup {
                    HStack {
                        TextField("Target Folder", text: $path)
                        Button("Choose…") { chooseFolder() }
                    }
                    Picker("Group", selection: $selectedGroupID) {
                        Text("Top Level").tag(UUID?.none)
                        ForEach(store.groups) { g in
                            Text(g.name).tag(Optional(g.id))
                        }
                    }
                }

                Picker("Icon Source", selection: $iconChoice) {
                    Text(isGroup ? "None" : "Folder Icon (Auto)").tag(0)
                    Text("SF Symbol").tag(1)
                    Text("Emoji").tag(2)
                    Text("Custom Image").tag(3)
                }.pickerStyle(.segmented)

                if iconChoice == 1 {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(32)), count: 8), spacing: 6) {
                        ForEach(Self.symbolChoices, id: \.self) { sym in
                            Button { symbolName = sym } label: {
                                Image(systemName: sym)
                                    .frame(width: 28, height: 28)
                                    .background(symbolName == sym ? Color.accentColor.opacity(0.25) : .clear, in: .rect(cornerRadius: 6))
                            }.buttonStyle(.plain)
                        }
                    }
                } else if iconChoice == 2 {
                    TextField("Emoji", text: $emojiText).frame(width: 80)
                } else if iconChoice == 3 {
                    HStack {
                        TextField("PNG / SVG / ICNS path", text: $imagePath)
                        Button("Pick Image…") { chooseImage() }
                    }
                }

                if !isGroup {
                    Picker("Corner Badge", selection: $badgeSymbol) {
                        ForEach(Self.badgeChoices, id: \.1) { title, sym in
                            Text(title).tag(sym)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Color Accent")
                    HStack(spacing: 8) {
                        ForEach(Self.colorChoices, id: \.1) { title, hex in
                            Button { tintHex = hex } label: {
                                ZStack {
                                    if hex.isEmpty {
                                        Circle().stroke(.secondary, lineWidth: 1.5).frame(width: 18, height: 18)
                                        Image(systemName: "slash.circle").font(.system(size: 11)).foregroundStyle(.secondary)
                                    } else {
                                        Circle().fill(Color(hex: hex) ?? .gray).frame(width: 18, height: 18)
                                    }
                                    if tintHex == hex {
                                        Circle().strokeBorder(.white, lineWidth: 2).frame(width: 20, height: 20)
                                    }
                                }
                            }.buttonStyle(.plain).help(title)
                        }
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Add" : "Save") {
                    let built = previewNode
                    if isNew {
                        if built.isGroup {
                            store.nodes.append(built)
                            store.save()
                        } else {
                            store.addFolder(built, toGroup: selectedGroupID)
                        }
                    } else {
                        store.update(built, targetGroupID: selectedGroupID)
                    }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!isGroup && path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        if !path.isEmpty { panel.directoryURL = URL(fileURLWithPath: path) }
        if panel.runModal() == .OK, let url = panel.url {
            path = url.path
            if name.isEmpty { name = FavoritesStore.suggestedNode(for: url).name }
        }
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false; panel.canChooseFiles = true
        panel.allowedContentTypes = [.png, .jpeg, .svg, .icns, .tiff]
        if panel.runModal() == .OK, let url = panel.url { imagePath = url.path }
    }
}

extension Color {
    init?(hex: String) {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}
