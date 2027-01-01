import SwiftUI
import AppKit
import FinderBreckCore

/// One line in the palette: somewhere to go, or something to do.
struct PaletteEntry: Identifiable {
    enum Kind: String {
        case path = "Go to", favorite = "Favorite", tab = "Open Tab", recent = "Recent", folder = "Here", found = "Folder", script = "Run", action = "Command", server = "Server"
        /// Between equally good matches, the places you chose yourself come first.
        var weight: Int {
            switch self {
            case .path: return 1000
            case .favorite: return 50
            case .tab: return 45
            case .folder: return 40
            case .recent: return 35
            case .server: return 32
            case .script: return 30
            case .action: return 25
            case .found: return 0
            }
        }
    }
    let id: String
    let title: String
    let detail: String
    let kind: Kind
    var symbol = "folder"
    var folder: URL?
    var run: @MainActor (Workspace.Place) -> Void

    /// How well `query` fits. Nil when it doesn't. Every word has to match somewhere.
    func score(_ query: String) -> Int? {
        var total = 0
        for word in query.split(separator: " ") {
            if let points = Self.score(String(word), in: title) { total += points }
            else if detail.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil { total += 100 }
            else { return nil }
        }
        return total + kind.weight
    }
    static func score(_ word: String, in text: String) -> Int? {
        if let found = text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) {
            if found.lowerBound == text.startIndex { return found.upperBound == text.endIndex ? 1000 : 800 }
            // The start of a later word beats the middle of one.
            return text[text.index(before: found.lowerBound)].isLetter ? 400 : 600
        }
        // The letters in order, each starting a word or following the last one: "mw" finds "Marketing Website".
        var index = text.startIndex, previous: String.Index?, starts = 0
        for letter in word.lowercased() {
            var cursor = index, hit: String.Index?
            while cursor < text.endIndex {
                let first = cursor == text.startIndex || !text[text.index(before: cursor)].isLetter
                let follows = previous.map { text.index(after: $0) == cursor } ?? false
                if text[cursor].lowercased() == String(letter), first || follows { hit = cursor; if first { starts += 1 }; break }
                cursor = text.index(after: cursor)
            }
            guard let hit else { return nil }
            previous = hit; index = text.index(after: hit)
        }
        return starts > 1 ? 250 : nil
    }
}

/// ⌘K: jump anywhere or run anything. Appears at once, because it's opened from the keyboard all day.
struct CommandPalette: View {
    let workspace: Workspace
    @State private var query = ""
    @State private var entries: [PaletteEntry] = []
    @State private var found: [PaletteEntry] = []
    @State private var matches: [PaletteEntry] = []
    @State private var chosen = 0
    @FocusState private var typing: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .top) {
                Color.black.opacity(scheme == .dark ? 0.28 : 0.12).contentShape(Rectangle()).onTapGesture(perform: close)
                panel
                    .frame(width: min(zoomed(640), space.size.width - 40))
                    .frame(maxHeight: max(200, min(zoomed(460), space.size.height - 60)), alignment: .top)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, min(zoomed(72), space.size.height * 0.1))
            }
        }
        .onAppear { entries = PaletteCatalog(workspace: workspace).entries; match(); typing = true }
        .task { await addScripts() }
        .task(id: query) { await search() }
        .onChange(of: query) { found = []; match() }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            HStack(spacing: zoomed(10)) {
                Image(systemName: "magnifyingglass").font(.ui(15)).foregroundStyle(.secondary)
                TextField("Jump to", text: $query, prompt: Text("Jump to a folder, type a path, or run a command"))
                    .textFieldStyle(.plain)
                    .font(.ui(16))
                    .focused($typing)
                    .onKeyPress(.downArrow) { move(1); return .handled }
                    .onKeyPress(.upArrow) { move(-1); return .handled }
                    .onKeyPress(keys: [.return], phases: .down) { press in
                        run(press.modifiers.contains(.command) ? .newTab : press.modifiers.contains(.option) ? .otherPane : .here)
                        return .handled
                    }
                    .onKeyPress(.tab) { complete(); return .handled }
                    .onExitCommand(perform: close)
            }
            .padding(.horizontal, zoomed(14))
            .frame(height: zoomed(48))
            Divider()
            if matches.isEmpty {
                Text("Nothing matches “\(query)”").font(.ui(12)).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(zoomed(28))
            } else { list }
            Divider()
            HStack(spacing: zoomed(14)) {
                hint("↩", "Open"); hint("⌘↩", "New Tab"); hint("⌥↩", "Other Pane"); hint("⇥", "Complete")
                Spacer()
                hint("esc", "Close")
            }
            .padding(.horizontal, zoomed(14))
            .frame(height: zoomed(30))
        }
        .background(.background, in: .rect(cornerRadius: 12))
        .clipShape(.rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(SkeuoTokens.topSpecular(scheme), lineWidth: 1) }
        .shadow(color: .black.opacity(0.45), radius: 30, y: 14)
    }
    private func hint(_ key: String, _ meaning: String) -> some View {
        HStack(spacing: zoomed(5)) { Text(key).font(.ui(10, weight: .medium)).skeuoKeycap(); Text(meaning).font(.ui(10.5)) }.foregroundStyle(.secondary)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(Array(matches.enumerated()), id: \.element.id) { index, entry in
                        Button { chosen = index; run(Workspace.clickedPlace) } label: { row(entry, chosen: index == chosen) }
                            .buttonStyle(.plain).id(entry.id)
                    }
                }
                .padding(zoomed(6))
            }
            .onChange(of: chosen) { if matches.indices.contains(chosen) { proxy.scrollTo(matches[chosen].id) } }
            .onChange(of: query) { if let first = matches.first { proxy.scrollTo(first.id, anchor: .top) } }
        }
        .frame(height: min(zoomed(360), CGFloat(matches.count) * zoomed(41) + zoomed(12)))
    }
    private func row(_ entry: PaletteEntry, chosen: Bool) -> some View {
        HStack(spacing: zoomed(10)) {
            if let folder = entry.folder { FileIcon(url: folder, size: zoomed(20), isDirectory: true) }
            else { Image(systemName: entry.symbol).font(.ui(13)).foregroundStyle(chosen ? .white : AppTheme.shared.accentColor).frame(width: zoomed(20)) }
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.title).font(.ui(13, weight: .medium)).lineLimit(1)
                if !entry.detail.isEmpty { Text(entry.detail).font(.ui(11)).foregroundStyle(chosen ? .white.opacity(0.85) : .secondary).lineLimit(1).truncationMode(.middle) }
            }
            Spacer(minLength: zoomed(8))
            Text(entry.kind.rawValue).font(.ui(10.5)).foregroundStyle(chosen ? .white.opacity(0.85) : .secondary)
        }
        .foregroundStyle(chosen ? .white : .primary)
        .padding(.horizontal, zoomed(10))
        .frame(height: zoomed(40))
        .background(chosen ? Color(nsColor: AppTheme.shared.selectionColor) : .clear, in: .rect(cornerRadius: 7))
        .contentShape(Rectangle())
    }

    // MARK: Doing

    private func close() { workspace.showingPalette = false; workspace.focusFiles() }
    private func move(_ step: Int) { if !matches.isEmpty { chosen = min(matches.count - 1, max(0, chosen + step)) } }
    private func run(_ place: Workspace.Place) {
        guard matches.indices.contains(chosen) else { return }
        let entry = matches[chosen]
        // Closed first, so a command can open a sheet or take the keyboard.
        workspace.showingPalette = false
        if entry.folder != nil { workspace.focusFiles() }
        entry.run(place)
    }
    /// Turns the highlighted folder into a path to keep typing from.
    private func complete() {
        guard matches.indices.contains(chosen), let folder = matches[chosen].folder else { return }
        let path = PathFormatter.format(folder, as: .tilde)
        query = path.hasSuffix("/") ? path : path + "/"
        DispatchQueue.main.async { (NSApp.keyWindow?.firstResponder as? NSTextView)?.moveToEndOfDocument(nil) }
    }

    // MARK: Finding

    private var text: String { query.trimmingCharacters(in: .whitespaces) }
    private var isPath: Bool { text.hasPrefix("/") || text.hasPrefix("~") || text.hasPrefix("./") || text.hasPrefix("../") || text.hasPrefix("file://") }
    private func match() {
        let text = text
        if ServerAddress.isServer(text) { matches = server(text) }
        else if isPath { matches = found }
        else if text.isEmpty { matches = entries.filter { [.favorite, .recent, .tab].contains($0.kind) } + entries.filter { $0.kind == .script || $0.kind == .action } }
        else {
            let scored: [(entry: PaletteEntry, score: Int)] = (entries + found).compactMap { entry in entry.score(text).map { (entry: entry, score: $0) } }
            let best = scored.sorted { first, second in
                first.score == second.score ? first.entry.title.count < second.entry.title.count : first.score > second.score
            }
            // A folder can be a favorite, a recent and an open tab at once. Show it once, in its best form.
            var seen = Set<String>(), shown: [PaletteEntry] = []
            for (entry, _) in best where shown.count < 40 {
                if let path = entry.folder?.path, !seen.insert(path).inserted { continue }
                shown.append(entry)
            }
            matches = shown
        }
        chosen = 0
    }
    private func search() async {
        let text = text, here = workspace.active.tab.url
        guard text.count > 1 || isPath, !ServerAddress.isServer(text) else { return }
        if isPath {
            let folders = await Task.detached(priority: .userInitiated) { TypedPath.suggestions(for: text, from: here) }.value
            if !Task.isCancelled { found = folders.map { place($0, .path) }; match() }
        } else {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let control = GitReadControl()
            let folders = await withTaskCancellationHandler {
                await Task.detached(priority: .userInitiated) { FileSearch.folders(named: text, control: control) }.value
            } onCancel: { control.cancel() }
            guard !Task.isCancelled else { return }
            let current = chosen
            found = folders.map { place($0, .found) }; match()
            chosen = min(current, max(0, matches.count - 1))
        }
    }
    private func place(_ folder: URL, _ kind: PaletteEntry.Kind) -> PaletteEntry {
        PaletteEntry(id: "\(kind.rawValue)|\(folder.path)", title: folder.displayName, detail: PathFormatter.format(folder, as: .tilde), kind: kind, folder: folder) { workspace.go(to: folder, in: $0) }
    }
    private func server(_ text: String) -> [PaletteEntry] {
        guard let address = try? ServerAddress(text) else { return [] }
        return [PaletteEntry(id: "server|typed", title: "Connect to \(address.serverName)", detail: address.display, kind: .server, symbol: "server.rack") { workspace.connect(to: text, in: $0) }]
    }
    private func addScripts() async {
        let folder = workspace.active.tab.url
        guard let node = await Task.detached(priority: .utility, operation: { ProjectContextDetector.detectNode(at: folder) }).value else { return }
        entries += node.scripts.map { script in
            PaletteEntry(id: "script|\(script)", title: "\(node.manager) run \(script)", detail: "In \(PathFormatter.format(node.root, as: .tilde))", kind: .script, symbol: "play.fill") { _ in
                workspace.runInTerminal("\(node.manager) run \(PathFormatter.shellEscape(script))", at: node.root)
            }
        }
        if !isPath { let current = chosen; match(); chosen = min(current, max(0, matches.count - 1)) }
    }
}

/// Everything the palette knows before anything is typed.
@MainActor private struct PaletteCatalog {
    let workspace: Workspace
    private var tab: BrowserTab { workspace.active.tab }

    var entries: [PaletteEntry] { favorites + tabs + recents + folders + servers + commands }

    private func folder(_ url: URL, _ kind: PaletteEntry.Kind, title: String? = nil, detail: String? = nil) -> PaletteEntry {
        PaletteEntry(id: "\(kind.rawValue)|\(url.path)", title: title ?? url.displayName, detail: detail ?? PathFormatter.format(url, as: .tilde), kind: kind, folder: url) { workspace.visit(url, in: $0) }
    }
    private var favorites: [PaletteEntry] {
        var seen = Set<String>()
        return (FavoritesStore.shared.allFolderFavorites.compactMap { node in node.path.map { (URL(fileURLWithPath: $0), node.name) } }
            + workspace.bookmarks.items.map { (URL(fileURLWithPath: $0.path), $0.name) })
            .filter { seen.insert($0.0.path).inserted }.map { folder($0.0, .favorite, title: $0.1) }
    }
    private var tabs: [PaletteEntry] {
        let panes = workspace.dual ? [workspace.left, workspace.right] : [workspace.left]
        return panes.flatMap { pane in pane.tabs.filter { $0 !== tab }.map { other in
            PaletteEntry(id: "tab|\(other.id)", title: other.url.displayName, detail: PathFormatter.format(other.url, as: .tilde), kind: .tab, folder: other.url) { _ in
                workspace.activeRight = pane === workspace.right; pane.activeID = other.id; workspace.focusFiles()
            }
        } }
    }
    private var recents: [PaletteEntry] { workspace.recentFolders.filter { $0.path != tab.url.path }.map { folder($0, .recent) } }
    private var servers: [PaletteEntry] {
        ServerList.shared.entries.compactMap { entry in
            guard let address = try? ServerAddress(entry.address) else { return nil }
            return PaletteEntry(id: "server|\(entry.address)", title: address.share.isEmpty ? address.serverName : address.share, detail: address.display, kind: .server, symbol: "server.rack") { workspace.connect(to: entry.address, in: $0) }
        }
    }
    private var folders: [PaletteEntry] {
        tab.items.filter(\.browsable).prefix(2000).map { item in
            PaletteEntry(id: "here|\(item.url.path)", title: item.name, detail: "In \(tab.url.displayName)", kind: .folder, folder: item.url) { workspace.go(to: item.url, in: $0) }
        }
    }

    private func command(_ title: String, _ detail: String = "", _ symbol: String, when: Bool = true, _ run: @escaping @MainActor () -> Void) -> PaletteEntry? {
        when ? PaletteEntry(id: "command|\(title)", title: title, detail: detail, kind: .action, symbol: symbol) { _ in run() } : nil
    }
    /// Only what can be done right now.
    private var commands: [PaletteEntry] {
        let tab = tab, items = tab.selected, urls = items.map(\.url), here = tab.url, options = ViewOptions.shared
        let some = !items.isEmpty, images = items.filter { FileFacts.rasterExtensions.contains($0.ext) }.map(\.url)
        let videos = items.filter { FileFacts.convertibleVideoExtensions.contains($0.ext) }.map(\.url)
        var list: [PaletteEntry?] = [
            command("New Folder", "⇧⌘N", "folder.badge.plus") { workspace.newFolder(in: here, tab: tab) },
            command("View as Icons", "⌘1", "square.grid.2x2", when: tab.viewMode != .icons) { tab.viewMode = .icons; workspace.focusFiles() },
            command("View as List", "⌘2", "list.bullet", when: tab.viewMode != .list) { tab.viewMode = .list; workspace.focusFiles() },
            command("View as Columns", "⌘3", "rectangle.split.3x1", when: tab.viewMode != .columns) { tab.viewMode = .columns; workspace.focusFiles() },
            command("View Options", "Text size, font, icons and columns · ⌘J", "slider.horizontal.3") { workspace.showingViewOptions = true },
            command("Toolbar Button Colors", "Color-code individual toolbar buttons", "paintpalette") { workspace.present(.toolbarColors) },
            command("Zoom In", "⌘+ · now \(options.zoomLabel)", "plus.magnifyingglass") { options.zoomIn() },
            command("Zoom Out", "⌘− · now \(options.zoomLabel)", "minus.magnifyingglass") { options.zoomOut() },
            command("Actual Size", "⌘0", "1.magnifyingglass", when: options.zoom != 1) { options.zoom = 1 },
            command(tab.showHidden ? "Hide Hidden Files" : "Show Hidden Files", "⇧⌘.", tab.showHidden ? "eye.slash" : "eye") { tab.toggleHidden() },
            command(workspace.dual ? "Show One Pane" : "Show Two Panes", "⇧⌘D", "rectangle.split.2x1") { workspace.dual.toggle() },
            command(workspace.stackedPanes ? "Panes Side by Side" : "Stack Panes", "", "rectangle.split.1x2", when: workspace.dual) { workspace.stackedPanes.toggle() },
            command(workspace.inspector ? "Hide Inspector" : "Show Inspector", "⌥⌘I", "sidebar.right") { workspace.inspector.toggle() },
            command(workspace.shellVisible ? "Hide Terminal" : "Show Terminal", "⌥⌘J", "terminal") { workspace.shellVisible.toggle() },
            command("Find Files", "⌘F", "magnifyingglass") { workspace.present(.search) },
            command("Connect to Server", "⇧⌘K", "server.rack") { workspace.present(.connect(ServerRequest())) },
            command("Filter This Folder", "⌥⌘F", "line.3.horizontal.decrease") { workspace.fieldRequest = .filter }
        ]
        for style in PathCopyFormat.allCases { list.append(command("Copy Path as \(style.rawValue)", some ? "" : "Of this folder", "link") { workspace.copyPaths(as: style) }) }
        list += [
            command("Rename \(items.count) Items", "Find and replace, numbering, case", "pencil", when: items.count > 1) { workspace.present(.batchRename(urls)) },
            command("Convert or Optimize Images", "WebP, AVIF, PNG, JPEG, HEIC", "photo.on.rectangle", when: !images.isEmpty) { workspace.present(.convert(ImageConversionRequest(urls: images, destination: here))) },
            command("Convert Videos", "MP4, MOV, M4V, WebM, GIF, M4A", "film", when: !videos.isEmpty) { workspace.present(.convertVideo(VideoConversionRequest(urls: videos, destination: here))) },
            command("Compress", "", "archivebox", when: some) { workspace.present(.archive(ArchiveRequest(urls: urls, destination: here))) },
            command("Move to Trash", "⌘⌫", "trash", when: some) { workspace.trashSelection() },
            command("Permissions", "", "lock", when: some) { workspace.present(.permissions(urls)) },
            command("Tags", "", "tag", when: some) { workspace.present(.tags(urls)) },
            command("Git Status and Diff", "", "arrow.triangle.branch", when: tab.git != nil) { workspace.present(.git(here)) },
            command("Compare or Sync Panes", "", "arrow.left.arrow.right", when: workspace.dual) { workspace.present(.compareFolders) },
            command("Folder Size", "What takes up space here", "chart.bar") { workspace.present(.analysis(AnalysisRequest(url: here, mode: .size))) },
            command("Find Duplicate Files", "", "doc.on.doc") { workspace.present(.analysis(AnalysisRequest(url: here, mode: .duplicates))) },
            command("Add This Folder to Favorites", "", "star") { workspace.pinToFavorites(here) },
            command("Tab Sets", "Save and restore sets of tabs", "rectangle.stack") { workspace.present(.tabSets) },
            command("Transfer Queue", "", "list.bullet.rectangle") { workspace.present(.queue) },
            command("Open Trash", "", "trash") { workspace.present(.trash) },
            command("Empty Trash", "⇧⌘⌫", "trash.slash") { workspace.emptyTrash() },
            command("Share", "AirDrop, Messages, Mail and more", "square.and.arrow.up", when: some) { workspace.share(urls) },
            command("Open This Folder in a New Window", "", "macwindow.badge.plus", when: workspace.openInNewWindow != nil) { workspace.openInNewWindow?(here) },
            command("Eject This Disk or Server", "⌘E", "eject", when: Workspace.ejectable(here) != nil) { workspace.ejectCurrent() },
            command("Processes", "", "cpu") { workspace.present(.processes) },
            command("Import Path Finder Favorites", "Replaces the sidebar", "square.and.arrow.down") { workspace.importPathFinderFavorites() }
        ]
        for app in DevAppLauncher.installedEditors() + DevAppLauncher.installedTerminals() {
            list.append(command("Open Folder in \(app.name)", here.displayName, app.symbol) { DevAppLauncher.open(here, in: app) })
        }
        return list.compactMap { $0 }
    }
}
