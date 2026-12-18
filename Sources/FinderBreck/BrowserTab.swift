import Foundation
import Observation
import FinderBreckCore

/// How a folder is laid out. Copied to new tabs and remembered for folders the user singles out.
struct FolderArrangement: Codable, Equatable, Sendable {
    var view: BrowserViewMode = .list
    var sort: BrowserSort = .name
    var ascending = true
    var foldersFirst = true
    var groupByKind = false
    var showHidden = false
}

@Observable @MainActor final class BrowserTab: Identifiable {
    let id = UUID()
    var url: URL
    var items: [BrowserItem] = [] { didSet { arrange() } }
    /// `items` filtered and in display order. Stored, because a single click reads it many times.
    private(set) var visible: [BrowserItem] = []
    /// The chosen rows in display order.
    private(set) var selected: [BrowserItem] = []
    /// Separate from `selected` so toolbars and menus update only when there starts or stops being a selection.
    private(set) var hasSelection = false
    var selection: Set<URL> = [] {
        didSet {
            guard selection != oldValue else { return }
            // Choosing something else cancels a selection that is still waiting for its files to appear.
            pendingSelection = []
            updateSelected()
        }
    }
    var filter = "" {
        didSet {
            guard filter != oldValue else { return }
            if viewMode == .columns && !filter.isEmpty {
                let match = NameFilter(filter)
                columnSelection = columnSelection.filter(match.matches)
                selection.formIntersection(Set(columnSelection.map(\.url)))
            }
            applyFilter()
        }
    }
    var showHidden = false { didSet { if showHidden != oldValue { rememberArrangement() } } }
    var foldersFirst = true { didSet { if foldersFirst != oldValue { arrange(); rememberArrangement() } } }
    var groupListByKind = false { didSet { if groupListByKind != oldValue { rememberArrangement() } } }
    var sort: BrowserSort = .name { didSet { if sort != oldValue { arrange(); rememberArrangement() } } }
    var ascending = true { didSet { if ascending != oldValue { arrange(); rememberArrangement() } } }
    var viewMode: BrowserViewMode = .list {
        didSet {
            guard oldValue != viewMode else { return }
            if !adoptingFolderView { preferences?.set(viewMode.rawValue, forKey: preferenceKey + ".viewMode") }
            let listedURLs = Set(items.map(\.url))
            let retained = columnSelection.filter { listedURLs.contains($0.url) }
            columnRoot = viewMode == .columns ? url : nil
            if oldValue == .columns { selection = Set(retained.map(\.url)) }
            columnSelection = viewMode == .columns ? items.filter { selection.contains($0.url) } : []
            updateSelected(); rememberArrangement()
        }
    }
    var order: BrowserOrder { BrowserOrder(sort: sort, ascending: ascending, foldersFirst: foldersFirst) }

    @ObservationIgnored private var arranged: [BrowserItem] = []
    @ObservationIgnored private var positions: [URL: Int]?

    // MARK: List View expanded folders
    /// Folders currently twirled open in List View.
    private(set) var expandedFolders: Set<URL> = []
    /// Sorted, filtered children of each expanded folder.
    private(set) var expandedChildren: [URL: [BrowserItem]] = [:]
    /// Expanded folders currently loading their contents off the main thread.
    private(set) var loadingExpanded: Set<URL> = []
    /// Bumped whenever expanded folders or their children change so List View updates deterministically.
    private(set) var expansionRevision = 0
    @ObservationIgnored private var rawExpandedItems: [URL: [BrowserItem]] = [:]
    @ObservationIgnored private var expandedGenerations: [URL: Int] = [:]

    func toggleExpand(_ folder: URL, recursive: Bool = false) {
        if expandedFolders.contains(folder) {
            collapse(folder, recursive: recursive)
        } else {
            expand(folder, recursive: recursive)
        }
    }

    func expand(_ folder: URL, recursive: Bool = false) {
        guard !expandedFolders.contains(folder) else { return }
        expandedFolders.insert(folder)
        expansionRevision += 1
        loadExpanded(folder, recursive: recursive)
    }

    func collapse(_ folder: URL, recursive: Bool = false) {
        guard expandedFolders.contains(folder) else { return }
        let prefix = folder.path == "/" ? "/" : folder.path + "/"
        expandedFolders.remove(folder)
        loadingExpanded.remove(folder)
        if recursive {
            for url in expandedFolders where url.path.hasPrefix(prefix) {
                expandedFolders.remove(url)
                loadingExpanded.remove(url)
            }
        }
        // Drop selection on any items hidden inside the collapsed subtree so Delete/Copy never hits hidden rows.
        let pruned = selection.filter { !$0.path.hasPrefix(prefix) }
        if pruned != selection { selection = pruned }
        expansionRevision += 1
    }

    private func clearExpandedFolders() {
        guard !expandedFolders.isEmpty || !rawExpandedItems.isEmpty || !loadingExpanded.isEmpty else { return }
        expandedFolders = []
        expandedChildren = [:]
        loadingExpanded = []
        rawExpandedItems = [:]
        expandedGenerations = [:]
        expansionRevision += 1
    }

    private func loadExpanded(_ folder: URL, recursive: Bool = false) {
        let token = (expandedGenerations[folder] ?? 0) + 1
        expandedGenerations[folder] = token
        loadingExpanded.insert(folder)
        expansionRevision += 1
        let hidden = showHidden, order = order
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> Result<FolderContents, Error> in
                Result { try FolderLoader.contents(of: folder, includeHidden: hidden, order: order) }
            }.value
            guard let self, expandedGenerations[folder] == token, expandedFolders.contains(folder) else { return }
            loadingExpanded.remove(folder)
            switch result {
            case .success(let contents):
                rawExpandedItems[folder] = contents.items
                rebuildExpandedChildren()
                if recursive {
                    // Option-click expands immediate subfolders as well (capped for safety on huge trees).
                    for child in contents.items where child.browsable {
                        if expandedFolders.count >= 40 { break }
                        if !expandedFolders.contains(child.url) { expand(child.url, recursive: false) }
                    }
                }
            case .failure:
                expandedFolders.remove(folder)
                rawExpandedItems[folder] = nil
                expandedChildren[folder] = nil
                expansionRevision += 1
            }
        }
    }

    private func reloadExpandedFolders() {
        for folder in expandedFolders {
            loadExpanded(folder, recursive: false)
        }
    }

    private func rebuildExpandedChildren() {
        guard !rawExpandedItems.isEmpty || !expandedChildren.isEmpty else { return }
        let order = order
        let nameFilter = filter.isEmpty ? nil : NameFilter(filter)
        var next: [URL: [BrowserItem]] = [:]
        for (folder, raw) in rawExpandedItems where expandedFolders.contains(folder) {
            let sorted = order.sorted(raw)
            next[folder] = nameFilter.map { sorted.filter($0.matches) } ?? sorted
        }
        expandedChildren = next
        expansionRevision += 1
        updateSelected()
    }

    /// All currently visible items in display order, including expanded folder children in List View.
    private var allVisibleItems: [BrowserItem] {
        guard viewMode == .list, !expandedFolders.isEmpty else { return visible }
        return BrowserListRow.make(
            visible,
            grouped: groupListByKind,
            foldersFirst: foldersFirst,
            expanded: expandedFolders,
            children: expandedChildren,
            loading: loadingExpanded
        ).compactMap(\.item)
    }

    private func arrange() {
        arranged = order.sorted(items)
        applyFilter()
        if !rawExpandedItems.isEmpty { rebuildExpandedChildren() }
    }
    private func applyFilter() {
        positions = nil
        visible = filter.isEmpty ? arranged : arranged.filter(NameFilter(filter).matches)
        if !rawExpandedItems.isEmpty { rebuildExpandedChildren() }
        updateSelected()
    }
    private func updateSelected() {
        var next: [BrowserItem] = []
        if !selection.isEmpty {
            if viewMode == .columns && !columnSelection.isEmpty {
                next = columnSelection.filter { selection.contains($0.url) }
            } else if viewMode == .list && !expandedFolders.isEmpty {
                let flattened = allVisibleItems
                next = flattened.filter { selection.contains($0.url) }
            } else {
                if positions == nil { positions = Dictionary(visible.enumerated().map { ($1.url, $0) }, uniquingKeysWith: { first, _ in first }) }
                next = selection.compactMap { positions?[$0] }.sorted().map { visible[$0] }
            }
        }
        if next != selected { selected = next }
        if hasSelection != !next.isEmpty { hasSelection = !next.isEmpty }
    }

    // MARK: Columns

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
    var columnSelection: [BrowserItem] = [] { didSet { updateSelected() } }
    var columnDirectories: [URL] { ColumnPath.directories(root: columnRoot ?? url, current: url) }
    /// The column with the keyboard. Nil before one has been used.
    var focusedColumn: URL?
    /// ← and → move between the columns on screen. Stepping right into a fresh column selects its first row.
    func stepColumn(_ step: Int, from folder: URL) {
        let trail = columnDirectories
        guard let index = trail.firstIndex(where: { $0.path == folder.path }), trail.indices.contains(index + step) else { return }
        focusedColumn = trail[index + step]
        if step > 0, index + 1 == trail.count - 1, columnSelection.first?.url.deletingLastPathComponent().path != url.path, let first = visible.first {
            selectInColumn([first], directory: url, among: visible)
        }
    }
    /// The rows of the column that was clicked last.
    @ObservationIgnored private var siblings: [BrowserItem] = []
    /// Makes `folder` the current column, so something new can be shown in it.
    func showColumn(_ folder: URL) { if viewMode == .columns && url.path != folder.path { selectInColumn([], directory: folder) } }
    /// `rows` is everything listed in that column.
    func selectInColumn(_ values: [BrowserItem], directory: URL, among rows: [BrowserItem] = []) {
        siblings = rows
        let destination = ColumnPath.destination(directory: directory, selected: values.map { ($0.url, $0.browsable) })
        let newSelection = Set(values.map(\.url))
        if destination.path != url.path {
            pushHistory()
            url = destination
            filter = ""
            columnSelection = values
            selection = newSelection
            load(entering: true)
            onNavigate?(destination)
        } else {
            columnSelection = values
            selection = newSelection
        }
    }

    /// The column holding the selection was listed again. Lets go of what is no longer there.
    func pruneColumnSelection(to items: [BrowserItem]) {
        let remaining = items.filter { selection.contains($0.url) }
        guard remaining != columnSelection else { return }
        let wanted = pendingSelection
        columnSelection = remaining; selection = Set(remaining.map(\.url))
        pendingSelection = wanted
    }

    // MARK: Remembered folder views

    /// Folders with their own arrangement. Nil for helper listings such as columns.
    @ObservationIgnored var folderViews: FolderViews?
    /// What the tab returns to after leaving a folder with its own arrangement.
    @ObservationIgnored private var usualArrangement: FolderArrangement?
    @ObservationIgnored private var adoptingFolderView = false
    var arrangement: FolderArrangement {
        get { FolderArrangement(view: viewMode, sort: sort, ascending: ascending, foldersFirst: foldersFirst, groupByKind: groupListByKind, showHidden: showHidden) }
        set {
            viewMode = newValue.view; sort = newValue.sort; ascending = newValue.ascending
            foldersFirst = newValue.foldersFirst; groupListByKind = newValue.groupByKind; showHidden = newValue.showHidden
        }
    }
    /// What a new tab or a saved session should start from: never another folder's private arrangement.
    var inheritableArrangement: FolderArrangement { usualArrangement ?? arrangement }
    var remembersFolderView: Bool {
        get { folderViews?.arrangement(for: url) != nil }
        set {
            if newValue { usualArrangement = usualArrangement ?? arrangement; folderViews?.set(arrangement, for: url) }
            else { folderViews?.set(nil, for: url) }
        }
    }
    private func rememberArrangement() {
        guard !adoptingFolderView, let folderViews, folderViews.arrangement(for: url) != nil else { return }
        folderViews.set(arrangement, for: url)
    }
    private func adopt(_ next: FolderArrangement) {
        guard next != arrangement else { return }
        adoptingFolderView = true; arrangement = next; adoptingFolderView = false
    }
    func adoptFolderView() {
        if let own = folderViews?.arrangement(for: url) {
            if usualArrangement == nil { usualArrangement = arrangement }
            adopt(own)
        } else if let usual = usualArrangement {
            usualArrangement = nil; adopt(usual)
        }
    }

    // MARK: Navigation

    private struct HistoryStep { var url: URL; var columnRoot: URL? }
    private var backSteps: [HistoryStep] = []
    private var forwardSteps: [HistoryStep] = []
    var history: [URL] { backSteps.map(\.url) }
    var future: [URL] { forwardSteps.map(\.url) }
    private func pushHistory() {
        backSteps.append(HistoryStep(url: url, columnRoot: columnRoot))
        forwardSteps = []
    }
    @ObservationIgnored var onNavigate: ((URL) -> Void)?
    @ObservationIgnored private var lastSelection: [String: Set<String>] = [:]
    @ObservationIgnored private var pendingSelection: Set<String> = []
    /// Bumped when the selection was chosen for the user and should scroll into view.
    private(set) var revealRevision = 0
    /// The view showing this path should start editing its name, then clear this.
    var renameRequest: String?
    /// The row to land on when `removed` disappears, so the keyboard keeps its place.
    func neighbor(of removed: [BrowserItem]) -> URL? {
        let gone = Set(removed.map(\.url)), rows = viewMode == .columns && !siblings.isEmpty ? siblings : visible
        guard let last = rows.lastIndex(where: { gone.contains($0.url) }) else { return nil }
        return (rows[(last + 1)...].first { !gone.contains($0.url) } ?? rows[..<last].last { !gone.contains($0.url) })?.url
    }
    private static func path(_ path: String, isInside folder: String) -> Bool { path == folder || path.hasPrefix(folder + "/") }
    /// A file or folder got a new name or place. Keeps the selection on it, and stays inside it when this tab was.
    func follow(_ old: URL, to new: URL) {
        if selection.contains(where: { $0.path == old.path }), old.deletingLastPathComponent().path == new.deletingLastPathComponent().path {
            select(paths: Set(selection.map { $0.path == old.path ? new.path : $0.path }))
        }
        guard Self.path(url.path, isInside: old.path) else { return }
        // In Column View the folder was only selected, so the trail stays where the folder used to be.
        if viewMode == .columns && old.deletingLastPathComponent().path != new.deletingLastPathComponent().path { leave(old); return }
        func moved(_ place: URL) -> URL {
            Self.path(place.path, isInside: old.path) ? URL(fileURLWithPath: new.path + place.path.dropFirst(old.path.count), isDirectory: true) : place
        }
        backSteps = backSteps.map { HistoryStep(url: moved($0.url), columnRoot: $0.columnRoot.map(moved)) }
        forwardSteps = forwardSteps.map { HistoryStep(url: moved($0.url), columnRoot: $0.columnRoot.map(moved)) }
        columnRoot = columnRoot.map(moved)
        let wanted = pendingSelection
        go(to: moved(url), selecting: wanted, columnRoot: columnRoot)
    }
    /// The folder at `gone` was removed. Steps back out to where it was.
    func leave(_ gone: URL) {
        guard Self.path(url.path, isInside: gone.path) else { return }
        let parent = gone.deletingLastPathComponent()
        func prune(_ steps: inout [HistoryStep]) {
            steps.removeAll { Self.path($0.url.path, isInside: gone.path) }
            for index in steps.indices {
                if let root = steps[index].columnRoot, Self.path(root.path, isInside: gone.path) { steps[index].columnRoot = parent }
            }
        }
        prune(&backSteps); prune(&forwardSteps)
        if let root = columnRoot, Self.path(root.path, isInside: gone.path) { columnRoot = parent }
        go(to: parent, columnRoot: columnRoot)
    }

    private func go(to destination: URL, selecting names: Set<String> = [], columnRoot desiredRoot: URL? = nil) {
        if selection.isEmpty { lastSelection[url.path] = nil }
        else if viewMode != .columns {
            if lastSelection.count >= 256 { lastSelection = [:] }
            lastSelection[url.path] = Set(selection.map(\.path))
        }
        let entering = destination.path != url.path
        if entering { url = destination; clearExpandedFolders() }
        columnSelection = []; selection = []; filter = ""; focusedColumn = nil
        pendingSelection = names; renameRequest = nil; siblings = []
        if entering { adoptFolderView() }
        if viewMode == .columns {
            if let root = desiredRoot, ColumnPath.directories(root: root, current: destination).count > 1 {
                columnRoot = root
            } else {
                columnRoot = destination
            }
        }
        load(entering: true)
    }
    /// Navigates to `destination`. Direct jumps (favorites, Go menu, typed paths) start Column View at `destination`;
    /// pass `keepingColumnRoot: true` when stepping within the current trail (Up, path bar).
    func navigate(_ destination: URL, selecting: [URL] = [], keepingColumnRoot: Bool = false) {
        if destination.path != url.path { pushHistory() }
        go(to: destination, selecting: Set(selecting.map(\.path)), columnRoot: keepingColumnRoot ? columnRoot : nil)
        onNavigate?(destination)
    }
    func back() {
        guard let previous = backSteps.popLast() else { return }
        forwardSteps.append(HistoryStep(url: url, columnRoot: columnRoot))
        go(to: previous.url, selecting: placeLeft(in: previous.url), columnRoot: previous.columnRoot)
    }
    func forward() {
        guard let next = forwardSteps.popLast() else { return }
        backSteps.append(HistoryStep(url: url, columnRoot: columnRoot))
        go(to: next.url, selecting: placeLeft(in: next.url), columnRoot: next.columnRoot)
    }
    var canGoUp: Bool { url.path != "/" }
    func goUp() {
        guard canGoUp else { return }
        navigate(url.deletingLastPathComponent(), selecting: viewMode == .columns ? [] : [url], keepingColumnRoot: true)
    }
    /// Returning to a folder lands where the user left it, or on the folder they came out of.
    private func placeLeft(in destination: URL) -> Set<String> {
        guard viewMode != .columns else { return [] }
        if let saved = lastSelection[destination.path] { return saved }
        let prefix = destination.path == "/" ? "/" : destination.path + "/"
        guard url.path.hasPrefix(prefix), let child = url.path.dropFirst(prefix.count).split(separator: "/").first else { return [] }
        return [prefix + child]
    }
    /// Selects files that may not be listed yet, such as ones an operation is about to create.
    func select(paths: Set<String>, renaming: Bool = false) {
        if renaming { renameRequest = paths.first }
        let present = allVisibleItems.filter { paths.contains($0.url.path) }
        guard present.count < paths.count else { choose(present); return }
        pendingSelection = paths
    }
    private func choose(_ rows: [BrowserItem]) {
        guard !rows.isEmpty else { return }
        if viewMode == .columns { columnSelection = rows }
        selection = Set(rows.map(\.url))
        revealRevision += 1
    }

    // MARK: Loading

    /// A listing is in progress.
    private(set) var loading = false
    /// The listing has taken long enough to be worth showing progress for.
    private(set) var slow = false
    private(set) var problem: FolderProblem?
    var error: String? { problem?.message }
    /// Where the folder really is, when the path on screen passes through a link.
    private(set) var realLocation: URL?
    /// Contents changed or were refreshed on request. Previews and project details follow this.
    private(set) var reloadRevision = 0
    /// Refreshed on request. Columns follow this; each one watches its own folder for everything else.
    private(set) var refreshRevision = 0
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var slowTask: Task<Void, Never>?

    init(_ url: URL, preferences: UserDefaults? = nil, preferenceKey: String = "browser", folderViews: FolderViews? = nil, arrangement start: FolderArrangement? = nil, seed: [BrowserItem] = []) {
        self.url = url; self.preferences = preferences; self.preferenceKey = preferenceKey; self.folderViews = folderViews
        if let raw = preferences?.string(forKey: preferenceKey + ".viewMode"), let mode = BrowserViewMode(rawValue: raw) {
            viewMode = mode
            columnRoot = mode == .columns ? url : nil
        }
        if let saved = preferences?.dictionary(forKey: preferenceKey + ".columnWidths") as? [String: Double] {
            columnWidths = saved.filter { $0.value.isFinite && (160...480).contains($0.value) }
        }
        if let start { adopt(start) }
        adoptFolderView()
        // Files already listed elsewhere appear at once, and the listing only confirms them.
        if !seed.isEmpty { items = seed }
        load(entering: seed.isEmpty)
    }
    /// Lists the folder again and updates only what changed.
    func reload() { load(entering: false) }
    /// For coming back from another app, where files may have been edited. Also looks at Git again.
    func recheck() { recheckRevision += 1; load(entering: false) }
    private(set) var recheckRevision = 0
    func refresh() { refreshRevision += 1; reloadRevision += 1; load(entering: false) }
    func toggleHidden() { showHidden.toggle(); reload() }

    private func load(entering: Bool) {
        observeDirectory()
        generation += 1
        let token = generation, directory = url, hidden = showHidden, order = order
        // Nothing needs redrawing when the listing matches what is on screen.
        let known = entering ? nil : items
        if !loading { loading = true }
        if entering && problem != nil { problem = nil }
        slowTask?.cancel()
        slowTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(entering ? 150 : 600))
            guard let self, !Task.isCancelled, generation == token, loading else { return }
            // Don't leave the previous folder's files under the new folder's name.
            if entering { items = [] }
            slow = true
        }
        if !entering && !expandedFolders.isEmpty { reloadExpandedFolders() }
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> Result<(FolderContents, changed: Bool), Error> in
                Result {
                    let contents = try FolderLoader.contents(of: directory, includeHidden: hidden, order: order)
                    return (contents, contents.items != known)
                }
            }.value
            guard let self, generation == token else { return }
            finish(result, directory: directory)
        }
    }
    private func finish(_ result: Result<(FolderContents, changed: Bool), Error>, directory: URL) {
        slowTask?.cancel()
        loading = false
        if slow { slow = false }
        let wanted = pendingSelection
        switch result {
        case .success(let (contents, changed)):
            if problem != nil { problem = nil }
            if realLocation != contents.realLocation { realLocation = contents.realLocation }
            if changed {
                items = contents.items
                reloadRevision += 1
                if !selection.isEmpty && (viewMode != .columns || columnSelection.isEmpty) {
                    var valid = Set(contents.items.map(\.url))
                    for (folder, kids) in expandedChildren where expandedFolders.contains(folder) {
                        valid.formUnion(kids.map(\.url))
                    }
                    selection.formIntersection(valid)
                }
            }
            if !wanted.isEmpty {
                let found = allVisibleItems.filter { wanted.contains($0.url.path) }
                if found.isEmpty { pendingSelection = wanted } else { choose(found) }
            }
        case .failure(let error):
            items = []
            problem = FolderProblem(error, folder: directory)
            if realLocation != nil { realLocation = nil }
            reloadRevision += 1
        }
    }

    // MARK: Git

    private(set) var git: FolderGitState?
    /// Reads the repository and keeps following it until the calling task ends, so commits and checkouts show up by themselves.
    func followGit() async {
        let folder = url
        let root = await Task.detached(priority: .utility) { FolderGit.root(of: folder) }.value
        guard !Task.isCancelled, url == folder else { return }
        guard let root else { if git != nil { git = nil }; return }
        if git.map({ $0.root.path != root.path }) == true { git = nil }
        await readGit(root, folder)
        let changes = AsyncStream<Void>(bufferingPolicy: .bufferingNewest(1)) { stream in
            let observer = DirectoryObserver(url: root.appendingPathComponent(".git")) { stream.yield() }
            stream.onTermination = { _ in withExtendedLifetime(observer) {} }
        }
        for await _ in changes {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, url == folder else { return }
            await readGit(root, folder)
        }
    }
    private func readGit(_ root: URL, _ folder: URL) async {
        let names = items.map(\.name)
        guard let snapshot = await GitReader.shared.snapshot(of: root) else { return }
        let next = await Task.detached(priority: .utility) { FolderGit.state(of: folder, names: names, snapshot: snapshot) }.value
        if !Task.isCancelled, url == folder, git != next { git = next }
    }

    // MARK: Watching

    @ObservationIgnored private var watcher: DirectoryObserver?
    @ObservationIgnored private var watchedURL: URL?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var watcherTask: Task<Void, Never>?
    private func observeDirectory() {
        guard watchedURL != url || (watcher == nil && watcherTask == nil) else { return }
        if watchedURL != nil && watchedURL != url { watcher = nil }
        let directory = url
        watchedURL = directory; watcherTask?.cancel()
        let changed: @Sendable () -> Void = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.url == directory else { return }
                self.refreshTask?.cancel()
                self.refreshTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled, let self, self.url == directory else { return }
                    // The path may now refer to a different entry, or be temporarily missing, so watch it afresh.
                    // The old watcher stays until its replacement is ready: changes in between must not be lost.
                    self.watchedURL = nil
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
}

/// One Git process per repository at a time, however many tabs and columns are showing it.
actor GitReader {
    static let shared = GitReader()
    private var running: [String: Task<GitStatusSnapshot?, Never>] = [:]
    private var recent: [String: (at: ContinuousClock.Instant, value: GitStatusSnapshot)] = [:]
    func snapshot(of root: URL) async -> GitStatusSnapshot? {
        if let last = recent[root.path], last.at.duration(to: .now) < .milliseconds(250) { return last.value }
        if let task = running[root.path] { return await task.value }
        let task = Task.detached(priority: .utility) { try? GitStatus.read(at: root) }
        running[root.path] = task
        let value = await task.value
        running[root.path] = nil
        if recent.count > 32 { recent = [:] }
        recent[root.path] = value.map { (.now, $0) }
        return value
    }
}

/// Folders that always open with their own arrangement, such as Downloads by date or an uploads folder as icons.
@Observable @MainActor final class FolderViews {
    static let shared = FolderViews()
    private static let key = "folderViews"
    @ObservationIgnored private let preferences: UserDefaults
    private(set) var saved: [String: FolderArrangement] = [:]
    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        if let data = preferences.data(forKey: Self.key), let stored = try? JSONDecoder().decode([String: FolderArrangement].self, from: data) { saved = stored }
    }
    func arrangement(for folder: URL) -> FolderArrangement? { saved[folder.path] }
    func set(_ arrangement: FolderArrangement?, for folder: URL) {
        guard saved[folder.path] != arrangement else { return }
        saved[folder.path] = arrangement
        if let data = try? JSONEncoder().encode(saved) { preferences.set(data, forKey: Self.key) }
    }
}
