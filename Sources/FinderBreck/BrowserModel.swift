import SwiftUI
import AppKit
import Observation
import FinderBreckCore

@Observable @MainActor final class BrowserPane {
    var tabs: [BrowserTab]
    var activeID: UUID
    let preferenceKey: String
    let preferences: UserDefaults
    @ObservationIgnored let folderViews: FolderViews
    private var closed: [(url: URL, arrangement: FolderArrangement, index: Int)] = []
    var canReopen: Bool { !closed.isEmpty }
    init(_ url: URL, preferenceKey: String, preferences: UserDefaults = .standard, folderViews: FolderViews? = nil) {
        self.preferenceKey = preferenceKey; self.preferences = preferences
        let views = folderViews ?? FolderViews(preferences: preferences)
        self.folderViews = views
        let tab = BrowserTab(url, preferences: preferences, preferenceKey: preferenceKey, folderViews: views)
        tabs = [tab]; activeID = tab.id
    }
    var tab: BrowserTab { tabs.first { $0.id == activeID } ?? tabs[0] }
    @ObservationIgnored var onNavigate: ((URL) -> Void)?
    func make(_ url: URL, arrangement: FolderArrangement? = nil) -> BrowserTab {
        let next = BrowserTab(url, preferences: preferences, preferenceKey: preferenceKey, folderViews: folderViews, arrangement: arrangement)
        next.onNavigate = onNavigate
        return next
    }
    /// New tabs keep the current tab's view, sorting and hidden-file setting.
    @discardableResult func add(_ url: URL? = nil, selecting: [URL] = []) -> BrowserTab {
        let next = make(url ?? tab.url, arrangement: tab.inheritableArrangement)
        tabs.append(next); activeID = next.id
        if !selecting.isEmpty { next.select(paths: Set(selecting.map(\.path))) }
        return next
    }
    func close(_ id: UUID) {
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        closed.append((tabs[index].url, tabs[index].inheritableArrangement, index))
        if closed.count > 20 { closed.removeFirst() }
        tabs.remove(at: index)
        // The neighbour takes over, so closing several tabs in a row stays in place.
        if activeID == id { activeID = tabs[min(index, tabs.count - 1)].id }
    }
    func closeOthers(_ id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        activeID = id
        for other in tabs.map(\.id) where other != id { close(other) }
    }
    func reopenClosed() {
        guard let last = closed.popLast() else { return }
        let tab = make(last.url, arrangement: last.arrangement)
        tabs.insert(tab, at: min(last.index, tabs.count)); activeID = tab.id
    }
    func cycle(by step: Int) {
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0.id == activeID }) else { return }
        activeID = tabs[(index + step + tabs.count) % tabs.count].id
    }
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

/// Everything a window can present, one at a time, from anywhere that knows the workspace.
enum WindowSheet {
    case search, queue, trash, tabSets, processes, compareFolders, toolbarColors
    case transfer(TransferRequest), archive(ArchiveRequest), convert(ImageConversionRequest), convertVideo(VideoConversionRequest), edit(TextEditorRequest), analysis(AnalysisRequest)
    case batchRename([URL]), tags([URL]), permissions([URL]), openWith([URL])
    case compareFiles(URL, URL), git(URL)
    case favorite(SidebarNode, group: UUID?, isNew: Bool)
    case connect(ServerRequest)
}
struct PresentedSheet: Identifiable { let id = UUID(); let kind: WindowSheet }
/// A text field the keyboard was sent to.
enum PaneField { case filter, path }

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
    let transfers: TransferQueue
    var sheet: PresentedSheet?
    var showingPalette = false
    @ObservationIgnored weak var window: NSWindow?
    /// Opens another window on a folder. Set by the window, which is what knows how.
    @ObservationIgnored var openInNewWindow: ((URL) -> Void)?
    /// The share list has to outlive the click that opened it.
    @ObservationIgnored var sharing: NSSharingServicePicker?
    func present(_ kind: WindowSheet) { sheet = PresentedSheet(kind: kind) }
    func importPathFinderFavorites() {
        let alert = NSAlert()
        alert.messageText = "Replace the sidebar with your Path Finder favorites?"
        alert.informativeText = "The favorites and groups you have here now will be removed."
        alert.addButton(withTitle: "Replace"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        switch FavoritesStore.shared.importFromPathFinder() {
        case .success(let count): note("Imported \(count) favorites from Path Finder")
        case .failure(let error): message = error.localizedDescription
        }
    }
    func pinToFavorites(_ folder: URL) { present(.favorite(FavoritesStore.suggestedNode(for: folder), group: nil, isNew: true)) }
    var busy: Bool { transfers.hasPending }
    private(set) var operationLog: [String] = []
    /// The change behind the latest line of `operationLog`, when it can be undone from the status bar.
    private(set) var lastChange: TransferJob?
    func note(_ text: String, job: TransferJob? = nil) {
        operationLog.insert(text, at: 0); lastChange = job
        if operationLog.count > 50 { operationLog.removeLast() }
    }
    var showingViewOptions = false
    /// Bumped to hand the keyboard to the active pane's files.
    private(set) var focusRevision = 0
    func focusFiles() { focusRevision += 1 }
    /// The active pane moves the keyboard there, then clears this.
    var fieldRequest: PaneField?
    func switchPane() { guard dual else { return }; activeRight.toggle(); focusFiles() }
    func activate(_ tab: BrowserTab) {
        let onRight = right.tabs.contains { $0 === tab }
        if activeRight != onRight { activeRight = onRight }
    }
    init(preferences: UserDefaults = .standard, startPath: URL? = nil, queueJournalURL: URL? = nil, transfers: TransferQueue? = nil, restoring: WorkspaceSnapshot? = nil) {
        self.preferences = preferences
        bookmarks = preferences === UserDefaults.standard ? .shared : FolderBookmarks(preferences: preferences)
        self.transfers = transfers ?? TransferQueue(journalURL: queueJournalURL)
        let home = FileManager.default.homeDirectoryForCurrentUser
        let initial = startPath ?? ProcessInfo.processInfo.environment["FINDERBRECK_START_PATH"].map { URL(fileURLWithPath: $0) } ?? home
        let views = preferences === UserDefaults.standard ? FolderViews.shared : FolderViews(preferences: preferences)
        left = BrowserPane(initial, preferenceKey: "left", preferences: preferences, folderViews: views)
        right = BrowserPane(initial.appendingPathComponent("Downloads"), preferenceKey: "right", preferences: preferences, folderViews: views)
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
        // Drilling down leaves the folder reached, not every one passed through on the way.
        if recentFolders.first?.path == std.deletingLastPathComponent().path { recentFolders.removeFirst() }
        recentFolders.removeAll { $0.path == std.path }
        recentFolders.insert(std, at: 0)
        if recentFolders.count > 12 { recentFolders = Array(recentFolders.prefix(12)) }
        if let data = try? JSONEncoder().encode(recentFolders.map(\.path)) {
            preferences.set(data, forKey: "recentFolders")
        }
    }
    func clearRecents() { recentFolders = []; preferences.removeObject(forKey: "recentFolders") }
    var active: BrowserPane { activeRight && dual ? right : left }
    var other: BrowserPane { activeRight ? left : right }
    func saveFavorites() { if let data = try? JSONEncoder().encode(favorites) { preferences.set(data, forKey: "favorites") } }
    func pin() { let url = active.tab.url; guard !favorites.contains(where: { $0.path == url.path }) else { return }; favorites.append(Favorite(name: url.lastPathComponent, path: url.path)); saveFavorites() }
    func stage(_ urls: [URL]) { for url in urls where url.isFileURL && !shelf.contains(url) { shelf.append(url) }; shelfVisible = true }
    func refresh() { for pane in [left, right] { for tab in pane.tabs { tab.refresh() } } }
    /// The app came back to the front. Only what is on screen can be out of date in a way anyone sees;
    /// other tabs watch their folders and are listed again when they are opened.
    func recheck() { for pane in dual ? [left, right] : [left] { pane.tab.recheck() } }
    var snapshot: WorkspaceSnapshot {
        func states(_ pane: BrowserPane) -> [TabSnapshot] {
            pane.tabs.map { tab in
                let usual = tab.inheritableArrangement
                return TabSnapshot(path: tab.url.path, view: usual.view, hidden: usual.showHidden, sort: usual.sort, ascending: usual.ascending, foldersFirst: usual.foldersFirst, filter: tab.filter, groupListByKind: usual.groupByKind)
            }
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
    func saveWorkspace() { persist(snapshot, key: "workspace"); note("Saved workspace") }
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
                guard let states, states.indices.contains(offset) else { return pane.make(URL(fileURLWithPath: path)) }
                let saved = states[offset]
                let tab = pane.make(URL(fileURLWithPath: path), arrangement: FolderArrangement(view: saved.view, sort: saved.sort, ascending: saved.ascending,
                    foldersFirst: saved.foldersFirst, groupByKind: saved.groupListByKind ?? false, showHidden: saved.hidden))
                tab.filter = saved.filter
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
    /// Folders open here (several open as tabs), packages and files open in their apps.
    func open(_ items: [BrowserItem]) {
        let folders = items.filter(\.browsable), files = items.filter { !$0.browsable }
        openFiles(files)
        if folders.count == 1 { active.tab.navigate(folders[0].url) }
        else if let first = folders.first {
            let tabs = folders.map { active.add($0.url) }
            active.activeID = tabs[0].id
            note("Opened “\(first.name)” and \(folders.count - 1) more in tabs")
        }
    }
    func open(_ item: BrowserItem) { open([item]) }
    private func openFiles(_ files: [BrowserItem]) {
        guard !files.isEmpty else { return }
        let tab = active.tab, origin = tab.url
        Task {
            let resolved = await Task.detached(priority: .userInitiated) { files.map { item in
                Result { () -> (url: URL, folder: Bool) in
                    if item.brokenLink { throw DirectoryListingError.missingOriginal(name: item.name, target: (try? FileManager.default.destinationOfSymbolicLink(atPath: item.url.path)) ?? "unknown location") }
                    let target = try FinderAlias.resolveIfAlias(item.url) ?? item.url
                    let values = try target.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                    return (target, values.isDirectory == true && values.isPackage != true)
                }
            } }.value
            // One request per app, so ten selected images arrive in one Preview window.
            var byApp: [URL: [URL]] = [:]
            for result in resolved {
                switch result {
                case .success(let (target, folder)):
                    // A slow provider must not redirect a tab the user has since navigated.
                    if folder { if tab.url == origin { tab.navigate(target) } }
                    else if target.pathExtension.lowercased() != "app", let app = NSWorkspace.shared.urlForApplication(toOpen: target) { byApp[app, default: []].append(target) }
                    else { NSWorkspace.shared.open(target) }
                case .failure(let error): message = error.localizedDescription
                }
            }
            for (app, urls) in byApp {
                NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: .init()) { _, error in
                    if let error { Task { @MainActor in self.message = error.localizedDescription } }
                }
            }
        }
    }
    enum Place { case here, newTab, otherPane }
    /// ⌘-click opens a new tab and ⌥-click uses the other pane.
    static var clickedPlace: Place {
        let flags = NSEvent.modifierFlags
        return flags.contains(.command) ? .newTab : flags.contains(.option) ? .otherPane : .here
    }
    /// Goes to this exact path, keeping a link's own path.
    func go(to folder: URL, in place: Place = .here) {
        switch place {
        case .here: active.tab.navigate(folder)
        case .newTab: active.add(folder)
        case .otherPane: dual = true; other.tab.navigate(folder)
        }
    }
    /// Goes to a saved shortcut. These are often links, so this lands in the real folder: the path bar,
    /// copied paths and the terminal then all agree on where you are.
    func visit(_ url: URL, in place: Place = .here) {
        if place == .otherPane { dual = true }
        let pane = place == .otherPane ? other : active
        let tab = pane.tab, origin = tab.url
        // A favorite on a server that isn't connected brings the server back first.
        if let server = ServerList.shared.offline(url) { present(.connect(ServerRequest(address: server.saved, immediately: true, folder: url, place: place))); return }
        Task {
            let target = await Task.detached(priority: .userInitiated) { DirectoryListing.linkTarget(of: url) }.value ?? url
            if place == .newTab { pane.add(target) }
            else if tab.url == origin { tab.navigate(target) }
        }
    }
    /// Shows items selected in the folder that holds them.
    func reveal(_ urls: [URL], newTab: Bool = true) {
        guard let first = urls.first else { return }
        let parent = first.deletingLastPathComponent(), siblings = urls.filter { $0.deletingLastPathComponent().path == parent.path }
        let tab: BrowserTab
        if active.tab.url.path == parent.path { tab = active.tab; tab.filter = ""; tab.select(paths: Set(siblings.map(\.path))) }
        else if newTab { tab = active.add(parent, selecting: siblings) }
        else { tab = active.tab; tab.navigate(parent, selecting: siblings) }
        if !tab.showHidden && siblings.contains(where: { $0.lastPathComponent.hasPrefix(".") }) { tab.toggleHidden() }
    }
    func showOriginal(of item: BrowserItem) {
        Task {
            let original = await Task.detached(priority: .userInitiated) {
                item.link ? DirectoryListing.resolved(item.url) : (try? FinderAlias.resolveIfAlias(item.url)) ?? nil
            }.value
            if let original { reveal([original]) } else { message = "The original of “\(item.name)” can’t be found." }
        }
    }
    func copyPaths(as style: PathCopyFormat = .posix, urls explicit: [URL]? = nil) {
        let targets = explicit ?? (active.tab.selected.isEmpty ? [active.tab.url] : active.tab.selected.map(\.url))
        guard !targets.isEmpty else { return }
        let formatted = PathFormatter.format(targets, as: style, relativeTo: active.tab.url)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(formatted, forType: .string)
        note("Copied \(targets.count == 1 ? style.rawValue : "\(targets.count) paths (\(style.rawValue))")")
    }
    @ObservationIgnored var cutPasteboardChangeCount: Int?
    func copyFiles(urls explicit: [URL]? = nil) {
        let targets = explicit ?? active.tab.selected.map(\.url)
        guard !targets.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(targets.map { $0 as NSURL })
        cutPasteboardChangeCount = nil
        note("Copied \(targets.count) \(targets.count == 1 ? "item" : "items")")
    }
    func cutFiles(urls explicit: [URL]? = nil) {
        let targets = explicit ?? active.tab.selected.map(\.url)
        guard !targets.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(targets.map { $0 as NSURL })
        cutPasteboardChangeCount = NSPasteboard.general.changeCount
        note("Cut \(targets.count) \(targets.count == 1 ? "item" : "items") (⌘V to move)")
    }
    /// Paste with the review sheet first.
    func pasteFiles() {
        let urls = Self.clipboardFiles()
        guard !urls.isEmpty else { message = "There are no files on the clipboard."; return }
        transfer(urls, to: active.tab.url, move: false)
    }
    /// Files are copied, or moved after Cut. Artwork copied from another app becomes a new file.
    func pasteFilesSmart(forceMove: Bool = false, into folder: URL? = nil) {
        let board = NSPasteboard.general, destination = folder ?? active.tab.url
        let urls = Self.clipboardFiles()
        guard !urls.isEmpty else {
            if let artwork = Self.clipboardArtwork() { pasteArtwork(artwork, into: destination, tab: active.tab) }
            return
        }
        let move = forceMove || (cutPasteboardChangeCount != nil && board.changeCount == cutPasteboardChangeCount)
        // Pasting back into the same folder makes a copy beside the original.
        let here = urls.contains { $0.deletingLastPathComponent().path == destination.path }
        place(urls, into: destination, move: move, policy: here && !move ? .keepBoth : .stop, label: move ? "Move" : "Paste") { [self] in
            if move { cutPasteboardChangeCount = nil }
        }
    }
    /// Requests from other apps. "Reveal" selects the item in its parent; "open" goes inside folders.
    func revealExternalURLs(_ urls: [URL], selecting: Bool = false) {
        let files = urls.filter(\.isFileURL).map(\.standardizedFileURL)
        guard !files.isEmpty else { return }
        let inside = selecting ? [] : files.filter { url in
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            return (values?.isDirectory == true && values?.isPackage != true) || DirectoryListing.linkTarget(of: url)?.hasDirectoryPath == true
        }
        for folder in inside where active.tab.url.path != folder.path { active.add(folder) }
        let rest = files.filter { !inside.contains($0) }
        if !rest.isEmpty { reveal(rest) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Runs a command in the built-in terminal, where its output stays next to the files.
    func runInTerminal(_ command: String, at folder: URL) {
        shellVisible = true
        if shell.run(command, at: folder) { note("Ran \(command)") }
        else { message = "The terminal is busy with another command. Stop it with Control-C, then try again." }
    }
    func terminal(at folder: URL? = nil) {
        let installed = DevAppLauncher.installedTerminals()
        guard let app = DevAppLauncher.preferred(from: installed, key: DevAppLauncher.terminalKey) else { message = "No terminal app could be found."; return }
        DevAppLauncher.open(folder ?? active.tab.url, in: app)
    }
}
