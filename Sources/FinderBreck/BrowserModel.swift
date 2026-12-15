import SwiftUI
import AppKit
import Observation
import FinderBreckCore

struct BrowserItem: Identifiable, Sendable {
    var id: URL { url }
    let url: URL
    let directory: Bool
    let link: Bool
    let size: Int64
    let modified: Date
    var created: Date = .distantPast
    let kind: String
    var tagColors: [FileTags.Color] = []
    var name: String { url.lastPathComponent }
    var ext: String { directory ? "" : url.pathExtension.lowercased() }
    var sizeLabel: String { directory ? "—" : ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }
}

enum BrowserSort: String, CaseIterable, Codable { case name = "Name", modified = "Modified", size = "Size", kind = "Kind" }
enum BrowserViewMode: String, CaseIterable, Codable { case list = "List", icons = "Icons", columns = "Columns" }

@Observable @MainActor final class BrowserTab: Identifiable {
    let id = UUID()
    var url: URL
    var items: [BrowserItem] = []
    var selection: Set<URL> = []
    var filter = "" {
        didSet {
            if viewMode == .columns && !filter.isEmpty {
                columnSelection = columnSelection.filter { $0.name.localizedStandardContains(filter) }
                selection.formIntersection(Set(columnSelection.map(\.url)))
            }
        }
    }
    var showHidden = false
    var foldersFirst = true
    var groupListByKind = false
    var sort: BrowserSort = .name
    var ascending = true
    var viewMode: BrowserViewMode = .list {
        didSet {
            if oldValue != viewMode {
                preferences?.set(viewMode.rawValue, forKey: preferenceKey + ".viewMode")
                let listedURLs = Set(items.map(\.url))
                let retained = columnSelection.filter { listedURLs.contains($0.url) }
                columnRoot = viewMode == .columns ? url : nil
                if oldValue == .columns { selection = Set(retained.map(\.url)) }
                columnSelection = viewMode == .columns ? items.filter { selection.contains($0.url) } : []
            }
        }
    }
    @ObservationIgnored private let preferences: UserDefaults?
    @ObservationIgnored private let preferenceKey: String
    var columnWidths: [String: Double] = [:]
    func columnWidth(for directory: URL) -> Double { columnWidths[directory.standardizedFileURL.path] ?? 220 }
    func setColumnWidth(_ width: Double, for directory: URL) {
        guard width.isFinite else { return }
        let key = directory.standardizedFileURL.path
        if columnWidths[key] == nil && columnWidths.count >= 128 { columnWidths = [:] }
        columnWidths[key] = min(480, max(160, width))
        preferences?.set(columnWidths, forKey: preferenceKey + ".columnWidths")
    }
    var columnRoot: URL?
    var columnSelection: [BrowserItem] = []
    var reloadRevision = 0
    var columnDirectories: [URL] { ColumnPath.directories(root: columnRoot ?? url, current: url) }
    func selectInColumn(_ values: [BrowserItem], directory: URL) {
        let destination = ColumnPath.destination(directory: directory, selected: values.map { ($0.url, $0.directory) })
        let newSelection = Set(values.map(\.url))
        if destination != url {
            history.append(url)
            future = []
            url = destination
            filter = ""
            columnSelection = values
            selection = newSelection
            reload()
            onNavigate?(destination)
        } else {
            columnSelection = values
            selection = newSelection
        }
    }
    var history: [URL] = []
    var future: [URL] = []
    var loading = false
    var error: String?
    private var generation = UUID()
    @ObservationIgnored private var watcher: DirectoryObserver?
    @ObservationIgnored private var watchedURL: URL?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var watcherTask: Task<Void, Never>?
    private func observeDirectory() {
        guard watchedURL != url || (watcher == nil && watcherTask == nil) else { return }
        let directory = url
        watchedURL = directory; watcher = nil; watcherTask?.cancel()
        let changed: @Sendable () -> Void = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.url == directory else { return }
                self.refreshTask?.cancel()
                self.refreshTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled else { return }
                    guard let self else { return }
                    // The path may now refer to a different entry, or be temporarily missing.
                    self.watcher = nil; self.watchedURL = nil
                    self.watcherTask?.cancel(); self.watcherTask = nil
                    self.reload()
                }
            }
        }
        watcherTask = Task { [weak self] in
            // Opening even an O_EVTONLY descriptor can block on cloud/network providers.
            let observer = await Task.detached(priority: .utility) {
                DirectoryObserver(url: directory, changed: changed)
            }.value
            guard !Task.isCancelled, let self, self.url == directory else { return }
            self.watcher = observer; self.watcherTask = nil
        }
    }
    init(_ url: URL, preferences: UserDefaults? = nil, preferenceKey: String = "browser") {
        self.url = url; self.preferences = preferences; self.preferenceKey = preferenceKey
        if let raw = preferences?.string(forKey: preferenceKey + ".viewMode"), let mode = BrowserViewMode(rawValue: raw) {
            viewMode = mode
            columnRoot = mode == .columns ? url : nil
        }
        if let saved = preferences?.dictionary(forKey: preferenceKey + ".columnWidths") as? [String: Double] {
            columnWidths = saved.filter { $0.value.isFinite && (160...480).contains($0.value) }
        }
        reload()
    }
    var selected: [BrowserItem] { (viewMode == .columns && !columnSelection.isEmpty ? columnSelection : visible).filter { selection.contains($0.url) } }
    var visible: [BrowserItem] {
        items.filter { filter.isEmpty || $0.name.localizedStandardContains(filter) }.sorted { a,b in
            if a.url == b.url { return false }
            if foldersFirst && a.directory != b.directory { return a.directory }
            let comparison: ComparisonResult
            switch sort {
            case .name: comparison = a.name.localizedStandardCompare(b.name)
            case .modified: comparison = a.modified == b.modified ? .orderedSame : (a.modified < b.modified ? .orderedAscending : .orderedDescending)
            case .size: comparison = a.size == b.size ? .orderedSame : (a.size < b.size ? .orderedAscending : .orderedDescending)
            case .kind: comparison = a.kind.localizedStandardCompare(b.kind)
            }
            // Stable tie-breaker also makes descending comparisons strictly ordered
            // when localized names compare equal (case or Unicode equivalents).
            let ordered = comparison == .orderedSame ? a.url.path < b.url.path : comparison == .orderedAscending
            return ascending ? ordered : !ordered
        }
    }
    @ObservationIgnored var onNavigate: ((URL) -> Void)?
    func navigate(_ destination: URL) {
        if destination != url { history.append(url); future = []; url = destination }
        columnSelection = []; selection = []; filter = ""; reload()
        onNavigate?(destination)
    }
    func back() { guard let previous = history.popLast() else { return }; future.append(url); url = previous; columnSelection = []; selection = []; filter = ""; reload() }
    func forward() { guard let next = future.popLast() else { return }; history.append(url); url = next; columnSelection = []; selection = []; filter = ""; reload() }
    func reload() {
        observeDirectory()
        reloadRevision += 1
        let token = UUID(); generation = token; loading = true; error = nil
        let directory = url, hidden = showHidden
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<[BrowserItem], Error> in
                Result {
                    let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey, .localizedTypeDescriptionKey]
                    return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys), options: hidden ? [] : [.skipsHiddenFiles]).map { url in
                        let v = try url.resourceValues(forKeys: keys)
                        return BrowserItem(url: url, directory: v.isDirectory == true || (v.isSymbolicLink == true && ((try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true)), link: v.isSymbolicLink == true, size: Int64(v.fileSize ?? 0), modified: v.contentModificationDate ?? .distantPast, created: v.creationDate ?? .distantPast, kind: v.localizedTypeDescription ?? "File", tagColors: FileTags.colorIndices(at: url))
                    }
                }
            }.value
            guard generation == token else { return }; loading = false
            switch result {
            case .success(let list):
                items = list
                if viewMode != .columns || columnSelection.isEmpty { selection.formIntersection(Set(list.map(\.url))) }
            case .failure(let problem): items = []; error = problem.localizedDescription
            }
        }
    }
}

@Observable @MainActor final class BrowserPane {
    var tabs: [BrowserTab]
    var activeID: UUID
    let preferenceKey: String
    let preferences: UserDefaults
    init(_ url: URL, preferenceKey: String, preferences: UserDefaults = .standard) {
        self.preferenceKey = preferenceKey; self.preferences = preferences
        let tab = BrowserTab(url, preferences: preferences, preferenceKey: preferenceKey)
        tabs = [tab]; activeID = tab.id
    }
    var tab: BrowserTab { tabs.first { $0.id == activeID } ?? tabs[0] }
    @ObservationIgnored var onNavigate: ((URL) -> Void)?
    func add(_ url: URL? = nil) {
        let next = BrowserTab(url ?? tab.url, preferences: preferences, preferenceKey: preferenceKey)
        next.onNavigate = onNavigate
        tabs.append(next); activeID = next.id
    }
    func close(_ id: UUID) { guard tabs.count > 1 else { return }; tabs.removeAll { $0.id == id }; if activeID == id { activeID = tabs[0].id } }
}
struct Favorite: Identifiable, Codable { var id = UUID(); var name: String; var path: String }
struct TabSnapshot: Codable, Equatable {
    var path: String
    var view: BrowserViewMode
    var hidden: Bool
    var sort: BrowserSort
    var ascending: Bool
    var foldersFirst: Bool
    var filter: String
    var groupListByKind: Bool? = nil
}
struct WorkspaceSnapshot: Codable, Equatable {
    var left: [String]; var right: [String]; var dual: Bool
    // Optional additions keep the original paths-only snapshot readable.
    var leftTabs: [TabSnapshot]? = nil
    var rightTabs: [TabSnapshot]? = nil
    var leftIndex: Int? = nil
    var rightIndex: Int? = nil
    var activeRight: Bool? = nil
    var inspector: Bool? = nil
    var shelfVisible: Bool? = nil
    var stackedPanes: Bool? = nil
    var bookmarksVisible: Bool? = nil
    var layout: ModuleLayout? = nil
}

@Observable @MainActor final class Workspace {
    @ObservationIgnored let preferences: UserDefaults
    var presets: [String: WorkspaceSnapshot] = [:]
    let left: BrowserPane
    let right: BrowserPane
    var activeRight = false
    var dual = true
    var stackedPanes = false
    var inspector = true
    var shelfVisible = false
    var bookmarksVisible = true
    var layout = ModuleLayout()
    var shellVisible = false
    let shell = ShellSession()
    let bookmarks: FolderBookmarks
    var recentFolders: [URL] = []
    var shelf: [URL] = []
    var favorites: [Favorite] = []
    var message: String?
    var operationBusy = false
    let transfers: TransferQueue
    var transferReview: TransferRequest?
    var busy: Bool { operationBusy || transfers.hasPending }
    var operationLog: [String] = []
    init(preferences: UserDefaults = .standard, startPath: URL? = nil, queueJournalURL: URL? = nil, transfers: TransferQueue? = nil, restoring: WorkspaceSnapshot? = nil) {
        self.preferences = preferences
        bookmarks = preferences === UserDefaults.standard ? .shared : FolderBookmarks(preferences: preferences)
        self.transfers = transfers ?? TransferQueue(journalURL: queueJournalURL)
        let home = FileManager.default.homeDirectoryForCurrentUser
        let initial = startPath ?? ProcessInfo.processInfo.environment["FINDERBRECK_START_PATH"].map { URL(fileURLWithPath: $0) } ?? home
        left = BrowserPane(initial, preferenceKey: "left", preferences: preferences); right = BrowserPane(initial.appendingPathComponent("Downloads"), preferenceKey: "right", preferences: preferences)
        if initial != home { right.tab.navigate(initial) }
        if let data = preferences.data(forKey: "recentFolders"), let paths = try? JSONDecoder().decode([String].self, from: data) {
            recentFolders = paths.map { URL(fileURLWithPath: $0) }
        }
        if let data = preferences.data(forKey: "favorites"), let saved = try? JSONDecoder().decode([Favorite].self, from: data) { favorites = saved }
        else { favorites = [("Home", home.path), ("Desktop", home.appendingPathComponent("Desktop").path), ("Downloads", home.appendingPathComponent("Downloads").path), ("Documents", home.appendingPathComponent("Documents").path), ("Applications · projects", home.appendingPathComponent("Applications").path), ("Applications · installed", "/Applications")].map { Favorite(name: $0.0, path: $0.1) } }
        if let data = preferences.data(forKey: "workspacePresets"), let saved = try? JSONDecoder().decode([String: WorkspaceSnapshot].self, from: data) { presets = saved }
        if startPath == nil && ProcessInfo.processInfo.environment["FINDERBRECK_START_PATH"] == nil {
            if let restoring { apply(restoring) }
            else if let data = preferences.data(forKey: "lastSession"), let saved = try? JSONDecoder().decode(WorkspaceSnapshot.self, from: data) { apply(saved) }
        }
        wireNavigationTracking()
    }
    func wireNavigationTracking() {
        let handler: (URL) -> Void = { [weak self] url in self?.recordRecent(url) }
        for pane in [left, right] {
            pane.onNavigate = handler
            for tab in pane.tabs { tab.onNavigate = handler }
        }
    }
    func recordRecent(_ url: URL) {
        let std = url.standardizedFileURL
        guard std.isFileURL, std.path != "/" else { return }
        recentFolders.removeAll { $0.standardizedFileURL == std }
        recentFolders.insert(std, at: 0)
        if recentFolders.count > 12 { recentFolders = Array(recentFolders.prefix(12)) }
        if let data = try? JSONEncoder().encode(recentFolders.map(\.path)) {
            preferences.set(data, forKey: "recentFolders")
        }
    }
    var active: BrowserPane { activeRight && dual ? right : left }
    var other: BrowserPane { activeRight ? left : right }
    func saveFavorites() { if let data = try? JSONEncoder().encode(favorites) { preferences.set(data, forKey: "favorites") } }
    func pin() { let url = active.tab.url; guard !favorites.contains(where: { $0.path == url.path }) else { return }; favorites.append(Favorite(name: url.lastPathComponent, path: url.path)); saveFavorites() }
    func stage(_ urls: [URL]) { for url in urls where url.isFileURL && !shelf.contains(url) { shelf.append(url) }; shelfVisible = true }
    func refresh() { for pane in [left, right] { for tab in pane.tabs { tab.reload() } } }
    var snapshot: WorkspaceSnapshot {
        func states(_ pane: BrowserPane) -> [TabSnapshot] {
            pane.tabs.map { TabSnapshot(path: $0.url.path, view: $0.viewMode, hidden: $0.showHidden, sort: $0.sort, ascending: $0.ascending, foldersFirst: $0.foldersFirst, filter: $0.filter, groupListByKind: $0.groupListByKind) }
        }
        return WorkspaceSnapshot(left: left.tabs.map { $0.url.path }, right: right.tabs.map { $0.url.path }, dual: dual,
            leftTabs: states(left), rightTabs: states(right),
            leftIndex: left.tabs.firstIndex { $0.id == left.activeID }, rightIndex: right.tabs.firstIndex { $0.id == right.activeID },
            activeRight: activeRight, inspector: inspector, shelfVisible: shelfVisible, stackedPanes: stackedPanes, bookmarksVisible: bookmarksVisible, layout: layout)
    }
    func saveSession() { persist(snapshot, key: "lastSession") }
    private func persist(_ state: WorkspaceSnapshot, key: String) {
        if let data = try? JSONEncoder().encode(state) { preferences.set(data, forKey: key) }
    }
    func saveWorkspace() { persist(snapshot, key: "workspace"); operationLog.insert("Saved workspace", at: 0) }
    func restoreWorkspace() {
        guard let data = preferences.data(forKey: "workspace"), let state = try? JSONDecoder().decode(WorkspaceSnapshot.self, from: data) else { message = "Save a workspace first."; return }
        apply(state)
    }
    func savePreset(named name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        presets[name] = snapshot; persistPresets()
    }
    func removePreset(named name: String) { presets.removeValue(forKey: name); persistPresets() }
    private func persistPresets() {
        if let data = try? JSONEncoder().encode(presets) { preferences.set(data, forKey: "workspacePresets") }
    }
    func apply(_ state: WorkspaceSnapshot) {
        guard !state.left.isEmpty, !state.right.isEmpty else { return }
        func restore(_ pane: BrowserPane, paths: [String], states: [TabSnapshot]?, index: Int?) {
            pane.tabs = paths.enumerated().map { offset, path in
                let tab = BrowserTab(URL(fileURLWithPath: path), preferences: preferences, preferenceKey: pane.preferenceKey)
                if let states, states.indices.contains(offset) {
                    let saved = states[offset]
                    tab.viewMode = saved.view; tab.showHidden = saved.hidden; tab.sort = saved.sort
                    tab.ascending = saved.ascending; tab.foldersFirst = saved.foldersFirst; tab.filter = saved.filter
                    tab.groupListByKind = saved.groupListByKind ?? false
                    tab.reload()
                }
                return tab
            }
            pane.activeID = pane.tabs[min(max(index ?? 0, 0), pane.tabs.count - 1)].id
        }
        restore(left, paths: state.left, states: state.leftTabs, index: state.leftIndex)
        restore(right, paths: state.right, states: state.rightTabs, index: state.rightIndex)
        dual = state.dual; activeRight = state.activeRight ?? false
        inspector = state.inspector ?? true; shelfVisible = state.shelfVisible ?? false; stackedPanes = state.stackedPanes ?? false; bookmarksVisible = state.bookmarksVisible ?? true
        layout = state.layout ?? ModuleLayout()
        wireNavigationTracking()
    }
    func chooseFolder() { let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.directoryURL = active.tab.url; if panel.runModal() == .OK, let url = panel.url { active.tab.navigate(url) } }
    func open(_ item: BrowserItem) {
        let tab = active.tab, origin = active.tab.url
        if item.directory { tab.navigate(item.url); return }
        Task {
            let result = await Task.detached(priority: .userInitiated) { Result { () -> (URL, Bool) in
                let target = try FinderAlias.resolveIfAlias(item.url) ?? item.url
                let directory = try target.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
                return (target, directory)
            } }.value
            // A slow provider must not redirect a tab the user has since navigated.
            guard tab.url == origin else { return }
            switch result {
            case .success(let (target, directory)):
                if directory { tab.navigate(target) } else { NSWorkspace.shared.open(target) }
            case .failure(let error): message = error.localizedDescription
            }
        }
    }
    func copyPaths(as style: PathCopyFormat = .posix, urls explicit: [URL]? = nil) {
        let targets = explicit ?? (active.tab.selected.isEmpty ? [active.tab.url] : active.tab.selected.map(\.url))
        guard !targets.isEmpty else { return }
        let formatted = PathFormatter.format(targets, as: style, relativeTo: active.tab.url)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(formatted, forType: .string)
        operationLog.insert("Copied \(targets.count == 1 ? style.rawValue : "\(targets.count) paths (\(style.rawValue))")", at: 0)
    }
    @ObservationIgnored var cutPasteboardChangeCount: Int?
    func copyFiles(urls explicit: [URL]? = nil) {
        let targets = explicit ?? active.tab.selected.map(\.url)
        guard !targets.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(targets.map { $0 as NSURL })
        cutPasteboardChangeCount = nil
        operationLog.insert("Copied \(targets.count) \(targets.count == 1 ? "item" : "items")", at: 0)
    }
    func cutFiles(urls explicit: [URL]? = nil) {
        let targets = explicit ?? active.tab.selected.map(\.url)
        guard !targets.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(targets.map { $0 as NSURL })
        cutPasteboardChangeCount = NSPasteboard.general.changeCount
        operationLog.insert("Cut \(targets.count) \(targets.count == 1 ? "item" : "items") (⌘V to move)", at: 0)
    }
    func pasteFiles() {
        let urls = (NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !urls.isEmpty else { message = "The clipboard contains no file URLs."; return }
        transfer(urls, to: active.tab.url, move: false)
    }
    func pasteFilesSmart(forceMove: Bool = false) {
        let pb = NSPasteboard.general
        let urls = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !urls.isEmpty else { return }
        let shouldMove = forceMove || (cutPasteboardChangeCount != nil && pb.changeCount == cutPasteboardChangeCount)
        let destination = active.tab.url.standardizedFileURL
        // If copying into the exact same folder, auto-duplicate with Keep Both (just like Finder ⌘C + ⌘V)
        let sameFolderCopy = !shouldMove && urls.contains { $0.standardizedFileURL.deletingLastPathComponent() == destination }
        let policy: ConflictPolicy = sameFolderCopy ? .keepBoth : .stop

        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try TransferPreview.make(sources: urls, destination: destination, move: shouldMove, policy: policy) }
            }.value
            switch result {
            case .success(let preview):
                guard !preview.plan.operations.isEmpty else { return }
                if shouldMove { cutPasteboardChangeCount = nil }
                run(preview.plan, label: shouldMove ? "Move" : "Paste")
            case .failure:
                // On any collision or validation issue, open the interactive review sheet so user can resolve safely.
                transferReview = TransferRequest(sources: urls, destination: destination, move: shouldMove, policy: .stop)
            }
        }
    }
    func revealExternalURLs(_ urls: [URL]) {
        let valid = urls.map(\.standardizedFileURL).filter { $0.isFileURL }
        guard let first = valid.first else { return }
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: first.path, isDirectory: &isDir)

        if valid.count == 1 && exists && isDir.boolValue {
            if active.tab.url.standardizedFileURL != first {
                active.add(first)
            }
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let parent = first.deletingLastPathComponent().standardizedFileURL
        if active.tab.url.standardizedFileURL != parent {
            active.add(parent)
        }
        let targetTab = active.tab
        let toSelect = Set(valid)
        targetTab.selection = toSelect
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(200))
            targetTab.selection = toSelect
            if targetTab.viewMode == .columns {
                let matching = targetTab.visible.filter { toSelect.contains($0.url.standardizedFileURL) }
                if !matching.isEmpty {
                    targetTab.columnSelection = matching
                }
            }
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func terminal() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { message = "Terminal could not be found."; return }
        NSWorkspace.shared.open([active.tab.url], withApplicationAt: app, configuration: .init()) { _, error in
            if let error { Task { @MainActor in self.message = error.localizedDescription } }
        }
    }
}
