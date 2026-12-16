import SwiftUI
import AppKit
import Observation
import SQLite3
import UniformTypeIdentifiers
import FinderBreckCore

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
    var recentCollapsed: Bool { didSet { preferences.set(recentCollapsed, forKey: "sidebar.recentCollapsed") } }
    var devicesCollapsed: Bool { didSet { preferences.set(devicesCollapsed, forKey: "sidebar.devicesCollapsed") } }
    @ObservationIgnored private let preferences: UserDefaults
    private static let storageKey = "sidebarFavoritesV2"

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        recentCollapsed = preferences.bool(forKey: "sidebar.recentCollapsed")
        devicesCollapsed = preferences.bool(forKey: "sidebar.devicesCollapsed")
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

    enum Spot { case into, before, after }
    /// Puts favorites beside another one, or inside a group.
    func insert(_ added: [SidebarNode], _ spot: Spot, _ target: UUID) {
        if spot == .into {
            guard let group = nodes.firstIndex(where: { $0.id == target && $0.isGroup }) else { return }
            nodes[group].children += added; nodes[group].isCollapsed = false
        } else if let index = nodes.firstIndex(where: { $0.id == target }) {
            nodes.insert(contentsOf: added, at: spot == .after ? index + 1 : index)
        } else if let group = nodes.firstIndex(where: { $0.children.contains { $0.id == target } }), let index = nodes[group].children.firstIndex(where: { $0.id == target }) {
            nodes[group].children.insert(contentsOf: added, at: spot == .after ? index + 1 : index)
        } else { return }
        save()
    }
    func move(_ id: UUID, _ spot: Spot, _ target: UUID) {
        guard id != target, let node = findNode(id), findNode(target) != nil else { return }
        remove(id); insert([node], spot, target)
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

// MARK: - Places

/// A disk, a server or a cloud folder.
struct SidebarLocation: Identifiable, Equatable, Sendable {
    let url: URL
    let name: String
    /// Nil for disks, which have icons of their own.
    var symbol: String?
    var ejectable = false
    var detail = ""
    var id: String { url.path }

    static func all() -> [SidebarLocation] { disks() + cloudFolders() }
    private static func disks() -> [SidebarLocation] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsLocalKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        return (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []).map { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            // Only the startup disk reports space for "important usage".
            let important = values?.volumeAvailableCapacityForImportantUsage ?? 0, free = important > 0 ? important : Int64(values?.volumeAvailableCapacity ?? 0)
            let total = Int64(values?.volumeTotalCapacity ?? 0)
            return SidebarLocation(url: url, name: values?.volumeName ?? url.lastPathComponent,
                ejectable: values?.volumeIsEjectable == true || values?.volumeIsRemovable == true || values?.volumeIsLocal == false,
                detail: total > 0 ? "\(free.formatted(.byteCount(style: .file))) free of \(total.formatted(.byteCount(style: .file)))" : "")
        }
    }
    private static func cloudFolders() -> [SidebarLocation] {
        let home = FileManager.default.homeDirectoryForCurrentUser, drive = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        let services = (try? FileManager.default.contentsOfDirectory(at: home.appendingPathComponent("Library/CloudStorage"), includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return (FileManager.default.fileExists(atPath: drive.path) ? [SidebarLocation(url: drive, name: "iCloud Drive", symbol: "icloud")] : [])
            + services.filter(\.hasDirectoryPath).map { SidebarLocation(url: $0, name: cloudName($0.lastPathComponent), symbol: "cloud") }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    /// "GoogleDrive-me@example.com" becomes "Google Drive · me@example.com".
    static func cloudName(_ folder: String) -> String {
        let parts = folder.split(separator: "-", maxSplits: 1).map(String.init)
        guard let service = parts.first else { return folder }
        let name = service.replacingOccurrences(of: #"(?<=[a-z])Drive$"#, with: " Drive", options: .regularExpression).replacingOccurrences(of: "One Drive", with: "OneDrive")
        return parts.count > 1 ? "\(name) · \(parts[1])" : name
    }
}

/// What the sidebar has to ask the disk about. Asked off the main thread, because a sleeping disk or an offline server can take seconds to answer.
@Observable @MainActor final class SidebarPlaces {
    private(set) var locations: [SidebarLocation] = []
    /// The real folder behind each saved place that is a link.
    private(set) var targets: [String: String] = [:]
    private(set) var missing: Set<String> = []

    func findLocations() async {
        let found = await Task.detached(priority: .userInitiated) { SidebarLocation.all() }.value
        if found != locations { locations = found }
    }
    func check(_ paths: Set<String>) async {
        let (targets, missing) = await Task.detached(priority: .utility) { () -> ([String: String], Set<String>) in
            var targets: [String: String] = [:], missing = Set<String>()
            for path in paths {
                if let target = DirectoryListing.linkTarget(of: URL(fileURLWithPath: path)) { targets[path] = target.path }
                else if !FileManager.default.fileExists(atPath: path) { missing.insert(path) }
            }
            return (targets, missing)
        }.value
        guard !Task.isCancelled else { return }
        if self.targets != targets { self.targets = targets }
        if self.missing != missing { self.missing = missing }
    }
    /// Where a saved place really is.
    func folder(at path: String) -> URL { URL(fileURLWithPath: targets[path] ?? path, isDirectory: true) }
}

// MARK: - Sidebar

struct FavoritesSidebar: View {
    let workspace: Workspace
    let store: FavoritesStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var places = SidebarPlaces()

    var body: some View {
        let here = workspace.active.tab.url.path
        let recents = workspace.recentFolders.filter { !places.missing.contains($0.path) }.prefix(8)
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(store.nodes) { node in
                        if node.isGroup { group(node, here: here) } else { favorite(node, in: nil, here: here) }
                    }
                    if !recents.isEmpty {
                        SidebarHeading(title: "Recent Folders", count: recents.count, collapsed: store.recentCollapsed) { fold { store.recentCollapsed.toggle() } }
                            .contextMenu { Button("Clear Recent Folders") { workspace.clearRecents() } }
                        if !store.recentCollapsed { ForEach(recents, id: \.path) { recent($0, here: here) } }
                    }
                    if !places.locations.isEmpty {
                        SidebarHeading(title: "Disks and Cloud", count: places.locations.count, collapsed: store.devicesCollapsed) { fold { store.devicesCollapsed.toggle() } }
                        if !store.devicesCollapsed { ForEach(places.locations) { location($0, here: here) } }
                    }
                }
                .padding(.horizontal, zoomed(8))
                .padding(.bottom, zoomed(12))
            }
            .scrollIndicators(.hidden)
            .onDrop(of: [.fileURL], delegate: SidebarPinTarget(store: store))
        }
        .background(SkeuoTokens.sidebarChassis(scheme))
        .overlay(alignment: .trailing) { Rectangle().fill(SkeuoTokens.bottomSeam(scheme)).frame(width: 1) }
        .task { await places.findLocations() }
        .task(id: saved) { await places.check(saved) }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in disksChanged() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in disksChanged() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didRenameVolumeNotification)) { _ in disksChanged() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await places.check(saved) } }
    }
    private var saved: Set<String> { Set(store.allFolderFavorites.compactMap(\.path) + workspace.recentFolders.map(\.path)) }
    private func disksChanged() { Task { await places.findLocations(); await places.check(saved) } }
    private func fold(_ change: () -> Void) { withAnimation(still ? nil : .easeOut(duration: 0.15), change) }

    private var header: some View {
        HStack(spacing: zoomed(8)) {
            Text("Favorites").font(.ui(12, weight: .semibold)).foregroundStyle(.secondary)
            Spacer()
            Menu {
                Button("Add This Folder…", systemImage: "star") { workspace.pinToFavorites(workspace.active.tab.url) }
                Button("New Group…", systemImage: "folder.badge.plus") { workspace.present(.favorite(.group("", tintHex: "#E63080"), group: nil, isNew: true)) }
                Divider()
                Button("Import from Path Finder…", systemImage: "square.and.arrow.down") { workspace.importPathFinderFavorites() }
            } label: {
                Image(systemName: "plus").font(.ui(10.5, weight: .bold)).foregroundStyle(.secondary).frame(width: zoomed(22), height: zoomed(20))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .skeuoRaised(cornerRadius: 5.5)
            .help("Add a favorite or a group. You can also drag folders in.")
            .accessibilityLabel("Add to Favorites")
        }
        .padding(.horizontal, zoomed(12))
        .padding(.vertical, zoomed(8))
    }

    // MARK: Groups and favorites

    @ViewBuilder private func group(_ group: SidebarNode, here: String) -> some View {
        SidebarHeading(title: group.name, count: group.children.count, collapsed: group.isCollapsed, node: group) { fold { store.toggleCollapse(group.id) } }
            .onDrag { SidebarDrag.begin(group.id) }
            .modifier(SidebarDropTarget(workspace: workspace, store: store, node: group, folder: nil))
            .contextMenu {
                Button("Add This Folder to “\(group.name)”…") { workspace.present(.favorite(FavoritesStore.suggestedNode(for: workspace.active.tab.url), group: group.id, isNew: true)) }
                if !group.children.isEmpty { Button("Open All in Tabs") { for child in group.children { if let path = child.path { workspace.visit(URL(fileURLWithPath: path), in: .newTab) } } } }
                Button("Edit Group…") { workspace.present(.favorite(group, group: nil, isNew: false)) }
                Divider()
                Button("Move Up") { store.moveTopLevel(group.id, by: -1) }
                Button("Move Down") { store.moveTopLevel(group.id, by: 1) }
                Divider()
                Button(group.children.isEmpty ? "Delete Group" : "Delete Group and \(group.children.count) Favorites", role: .destructive) { store.remove(group.id) }
            }
        if !group.isCollapsed {
            ForEach(group.children) { favorite($0, in: group.id, here: here).padding(.leading, zoomed(8)) }
        }
    }

    private func favorite(_ node: SidebarNode, in group: UUID?, here: String) -> some View {
        let path = node.path ?? "", saved = URL(fileURLWithPath: path), missing = places.missing.contains(path)
        return Button { workspace.visit(saved, in: Workspace.clickedPlace) } label: {
            SidebarLabel(name: node.name, active: here == path || here == places.targets[path], dot: node.tintHex.flatMap(Color.init(hex:))) {
                SidebarNodeIcon(node: node, size: zoomed(17))
            }
            .opacity(missing ? 0.45 : 1)
        }
        .buttonStyle(.plain)
        .help(missing ? "\(path)\nThis folder can’t be found. It may have been moved, or its disk isn’t connected." : places.targets[path].map { "\($0)\nLinked from \(path)" } ?? path)
        .onDrag { SidebarDrag.begin(node.id) }
        .modifier(SidebarDropTarget(workspace: workspace, store: store, node: node, folder: places.folder(at: path)))
        .contextMenu {
            placeMenu(saved)
            Button(missing ? "Locate…" : "Edit Name, Icon and Color…") { workspace.present(.favorite(node, group: group, isNew: false)) }
            Menu("Move to Group") {
                Button("No Group") { store.moveNode(node.id, toGroup: nil) }.disabled(group == nil)
                if !store.groups.isEmpty { Divider() }
                ForEach(store.groups) { other in Button(other.name) { store.moveNode(node.id, toGroup: other.id) }.disabled(group == other.id) }
            }
            Button("Move Up") { if let group { store.moveChild(node.id, inGroup: group, by: -1) } else { store.moveTopLevel(node.id, by: -1) } }
            Button("Move Down") { if let group { store.moveChild(node.id, inGroup: group, by: 1) } else { store.moveTopLevel(node.id, by: 1) } }
            Divider()
            Button("Remove from Favorites", role: .destructive) { store.remove(node.id) }
        }
    }
    /// The same for anything that leads to a folder.
    @ViewBuilder private func placeMenu(_ folder: URL) -> some View {
        Button("Open in New Tab") { workspace.visit(folder, in: .newTab) }
        Button("Open in Other Pane") { workspace.visit(folder, in: .otherPane) }
        Button("Copy Path") { workspace.copyPaths(as: .posix, urls: [places.folder(at: folder.path)]) }
        Button("Open in Terminal") { workspace.terminal(at: places.folder(at: folder.path)) }
        Divider()
    }

    // MARK: Recents and disks

    private func recent(_ folder: URL, here: String) -> some View {
        Button { workspace.visit(folder, in: Workspace.clickedPlace) } label: {
            SidebarLabel(name: folder.displayName, active: here == folder.path || here == places.targets[folder.path]) { FileIcon(url: folder, size: zoomed(16), isDirectory: true) }
        }
        .buttonStyle(.plain)
        .help(folder.path)
        .takesFiles(into: places.folder(at: folder.path), workspace, cornerRadius: 6)
        .contextMenu { placeMenu(folder); Button("Add to Favorites…") { workspace.pinToFavorites(folder) } }
    }

    private func location(_ place: SidebarLocation, here: String) -> some View {
        let active = here == place.url.path
        return Button { workspace.visit(place.url, in: Workspace.clickedPlace) } label: {
            SidebarLabel(name: place.name, active: active) {
                if let symbol = place.symbol { Image(systemName: symbol).font(.ui(13)).foregroundStyle(active ? .white : AppTheme.shared.accentColor).frame(width: zoomed(17)) }
                else { Image(nsImage: AppTheme.shared.image(for: place.url)).resizable().scaledToFit().frame(width: zoomed(17), height: zoomed(17)) }
            }
            .padding(.trailing, place.ejectable ? zoomed(20) : 0)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if place.ejectable {
                Button { eject(place) } label: { Image(systemName: "eject.fill").font(.ui(10)).foregroundStyle(.secondary).frame(width: zoomed(20), height: zoomed(20)) }
                    .buttonStyle(.press).help("Eject \(place.name)").accessibilityLabel("Eject \(place.name)")
            }
        }
        .help(place.detail.isEmpty ? place.url.path : "\(place.url.path)\n\(place.detail)")
        .takesFiles(into: place.url, workspace, cornerRadius: 6)
        .contextMenu {
            placeMenu(place.url)
            Button("Add to Favorites…") { workspace.pinToFavorites(place.url) }
            if place.ejectable { Button("Eject") { eject(place) } }
        }
    }
    private func eject(_ place: SidebarLocation) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        // Tabs on the disk would be left pointing at nothing.
        for tab in workspace.left.tabs + workspace.right.tabs where tab.url.path == place.url.path || tab.url.path.hasPrefix(place.url.path + "/") { tab.navigate(home) }
        FileManager.default.unmountVolume(at: place.url, options: [.allPartitionsAndEjectDisk, .withoutUI]) { error in
            Task { @MainActor in
                if let error { workspace.message = "“\(place.name)” couldn’t be ejected. \(error.localizedDescription)" }
                else { workspace.note("Ejected “\(place.name)”") }
                await places.findLocations()
            }
        }
    }
}

private struct SidebarHeading: View {
    let title: String
    let count: Int
    let collapsed: Bool
    /// The group this heads, for its color and icon.
    var node: SidebarNode?
    let action: () -> Void
    var body: some View {
        let tint = node?.tintHex.flatMap(Color.init(hex:))
        Button(action: action) {
            HStack(spacing: zoomed(5)) {
                Image(systemName: "chevron.down")
                    .font(.ui(8.5, weight: .bold))
                    .foregroundStyle(tint ?? .secondary)
                    .rotationEffect(.degrees(collapsed ? -90 : 0))
                    .frame(width: zoomed(10))
                if let node, node.iconMode != .auto { SidebarNodeIcon(node: node, size: zoomed(14)) }
                else if let tint { Circle().fill(tint).frame(width: zoomed(6), height: zoomed(6)) }
                Text(title).font(.ui(11, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                if collapsed && count > 0 { Text("\(count)").font(.ui(10, design: .monospaced)).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, zoomed(6))
            .padding(.top, zoomed(10))
            .padding(.bottom, zoomed(3))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(collapsed ? "Collapsed" : "Expanded")
    }
}

private struct SidebarLabel<Icon: View>: View {
    let name: String
    let active: Bool
    var dot: Color?
    @ViewBuilder let icon: Icon
    var body: some View {
        HStack(spacing: zoomed(8)) {
            icon
            Text(name).font(.ui(12.5, weight: active ? .semibold : .regular)).foregroundStyle(active ? .white : .primary).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 2)
            if let dot { Circle().fill(dot).overlay(Circle().stroke(.white.opacity(0.35), lineWidth: 0.5)).frame(width: zoomed(6.5), height: zoomed(6.5)) }
        }
        .padding(.horizontal, zoomed(8))
        .padding(.vertical, zoomed(4.5))
        .modifier(SidebarRowHighlight(isActive: active, accent: Color(nsColor: AppTheme.shared.selectionColor)))
        .contentShape(Rectangle())
    }
}

// MARK: - Sidebar drag and drop

/// The favorite being dragged. A drag carries only text, so this remembers which drag that text belongs to.
@MainActor private enum SidebarDrag {
    private static var node: UUID?, change: Int?
    static func begin(_ id: UUID) -> NSItemProvider { node = id; change = nil; return NSItemProvider(object: id.uuidString as NSString) }
    static var current: UUID? {
        guard let node else { return nil }
        let count = NSPasteboard(name: .drag).changeCount
        if change == nil { change = count }
        return change == count ? node : nil
    }
}

/// Files go into the folder under the pointer. Folders dropped between two rows become favorites there, and favorites can be dragged into a new order.
private struct SidebarDropTarget: ViewModifier, DropDelegate {
    let workspace: Workspace
    let store: FavoritesStore
    let node: SidebarNode
    /// Nil for a group.
    let folder: URL?
    @State private var spot: FavoritesStore.Spot?
    @State private var height: CGFloat = 26

    func body(content: Content) -> some View {
        let accent = AppTheme.shared.accentColor
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .overlay { if spot == .into { RoundedRectangle(cornerRadius: 6).stroke(accent, lineWidth: 2) } }
            .overlay(alignment: spot == .before ? .top : .bottom) { if spot == .before || spot == .after { Capsule().fill(accent).frame(height: 2) } }
            .onDrop(of: [.fileURL, .utf8PlainText], delegate: self)
    }
    private func plan(_ info: DropInfo) -> (spot: FavoritesStore.Spot, operation: DropOperation)? {
        let place = info.location.y / max(1, height)
        guard let file = DraggedFiles.first else {
            guard let dragged = SidebarDrag.current.flatMap(store.findNode), dragged.id != node.id else { return nil }
            if node.isGroup && !dragged.isGroup { return (.into, .move) }
            if dragged.isGroup && store.groupContaining(node.id) != nil { return nil }
            return (place < 0.5 ? .before : .after, .move)
        }
        let edge: FavoritesStore.Spot? = place < 0.25 ? .before : place > 0.75 ? .after : nil
        if DraggedFiles.isFolder(file), let spot = node.isGroup ? .into : edge { return (spot, .copy) }
        guard let folder else { return nil }
        let operation = DraggedFiles.operation(onto: folder)
        return operation == .forbidden ? nil : (.into, operation)
    }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        let plan = plan(info)
        if spot != plan?.spot { spot = plan?.spot }
        return DropProposal(operation: plan?.operation ?? .forbidden)
    }
    func dropExited(info: DropInfo) { spot = nil }
    func performDrop(info: DropInfo) -> Bool {
        let plan = plan(info)
        spot = nil
        guard let plan else { return false }
        if DraggedFiles.first == nil { if let id = SidebarDrag.current { store.move(id, plan.spot, node.id) } }
        else if plan.spot == .into, let folder { return workspace.drop(DraggedFiles.all, onto: folder) }
        else { store.insert(DraggedFiles.all.filter(DraggedFiles.isFolder).map(FavoritesStore.suggestedNode), plan.spot, node.id) }
        return true
    }
}
/// The empty part of the sidebar: folders dropped there are added at the end.
private struct SidebarPinTarget: DropDelegate {
    let store: FavoritesStore
    private var folders: [URL] { DraggedFiles.all.filter(DraggedFiles.isFolder) }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: DraggedFiles.first.map(DraggedFiles.isFolder) == true ? .copy : .forbidden) }
    func performDrop(info: DropInfo) -> Bool {
        let folders = folders
        for folder in folders { store.addFolder(FavoritesStore.suggestedNode(for: folder)) }
        return !folders.isEmpty
    }
}

struct SidebarNodeIcon: View {
    let node: SidebarNode
    let size: CGFloat

    var body: some View {
        icon.frame(width: size, height: size)
            .overlay(alignment: .bottomTrailing) {
                if let badge = node.badgeSymbol, !badge.isEmpty {
                    Image(systemName: badge)
                        .font(.system(size: size * 0.48, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(1.5)
                        .background(Circle().fill(Color(nsColor: AppTheme.shared.selectionColor)))
                        .offset(x: 2, y: 2)
                }
            }
    }
    private var tint: Color { node.tintHex.flatMap(Color.init(hex:)) ?? AppTheme.shared.accentColor }
    @ViewBuilder private var icon: some View {
        switch node.iconMode {
        case .auto:
            if let path = node.path { Image(nsImage: AppTheme.shared.icon(for: URL(fileURLWithPath: path), isDirectory: true)).resizable().scaledToFit() }
            else { symbol("folder.fill") }
        case .imageFile(let path):
            if let image = AppTheme.shared.picture(at: path) { Image(nsImage: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 3)) }
            else { symbol("photo").opacity(0.6) }
        case .symbol(let name): symbol(name)
        case .emoji(let emoji): Text(emoji).font(.system(size: size * 0.85))
        }
    }
    private func symbol(_ name: String) -> some View { Image(systemName: name).font(.system(size: size * 0.8)).foregroundStyle(tint) }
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
