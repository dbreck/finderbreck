import SwiftUI
import AppKit
import FinderBreckCore

/// One side of the window: tabs, the path, the files and their count. Each part is its own view,
/// so clicking a file redraws the count and leaves the rest alone.
struct PaneView: View {
    let workspace: Workspace
    let pane: BrowserPane
    let isRight: Bool
    @Environment(\.colorScheme) private var scheme
    @State private var width: CGFloat = 0

    var body: some View {
        let tab = pane.tab, active = workspace.activeRight == isRight || !workspace.dual
        // Room for the path and the filter side by side.
        let wide = width >= zoomed(760)
        VStack(spacing: 0) {
            PaneTabs(workspace: workspace, pane: pane, active: active)
            VStack(spacing: zoomed(5)) {
                HStack(spacing: zoomed(8)) {
                    PathBar(workspace: workspace, pane: pane, tab: tab, active: active)
                    if wide { PaneControls(workspace: workspace, tab: tab, active: active, wide: true) }
                }
                if !wide { PaneControls(workspace: workspace, tab: tab, active: active, wide: false) }
            }
            .padding(.horizontal, zoomed(10))
            .padding(.vertical, zoomed(6))
            .background { LinearGradient(colors: [SkeuoTokens.deckTop(scheme), SkeuoTokens.deckBottom(scheme)], startPoint: .top, endPoint: .bottom) }
            if tab.url.path == Self.trash { trashBanner }
            Rectangle().fill(SkeuoTokens.bottomSeam(scheme)).frame(height: 1)
            PaneContents(workspace: workspace, tab: tab, active: active)
            PaneFooter(workspace: workspace, tab: tab, active: active)
        }
        .frame(minWidth: 180, maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        // Coarse steps, so dragging the window's edge doesn't redraw the pane for every pixel.
        .onGeometryChange(for: CGFloat.self) { ($0.size.width / 20).rounded(.down) * 20 } action: { width = $0 }
    }

    private static let trash = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").path
    private var trashBanner: some View {
        HStack(spacing: zoomed(10)) {
            Image(systemName: "trash.fill").foregroundStyle(.red)
            Text("Trash").font(.ui(11, weight: .semibold))
            Spacer()
            Button("Restore or Empty…") { workspace.present(.trash) }.controlSize(.small)
        }
        .padding(.horizontal, zoomed(12))
        .padding(.vertical, zoomed(6))
        .background(Color.red.opacity(0.12))
    }
}

/// A plain button that gives way a little when pressed.
struct PressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var still
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && !still ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
extension ButtonStyle where Self == PressStyle { static var press: PressStyle { PressStyle() } }

extension View {
    /// Takes files dropped here into `folder`, and lights up while they hover.
    func takesFiles(into folder: URL, _ workspace: Workspace, cornerRadius: CGFloat = 5.5, hovering: ((Bool) -> Void)? = nil) -> some View {
        modifier(FileDropTarget(workspace: workspace, folder: folder, cornerRadius: cornerRadius, hovering: hovering))
    }
}
private struct FileDropTarget: ViewModifier, DropDelegate {
    let workspace: Workspace
    let folder: URL
    let cornerRadius: CGFloat
    let hovering: ((Bool) -> Void)?
    @State private var targeted = false
    func body(content: Content) -> some View {
        content
            .overlay { if targeted { RoundedRectangle(cornerRadius: cornerRadius).stroke(AppTheme.shared.accentColor, lineWidth: 2) } }
            .onDrop(of: [.fileURL], delegate: self)
    }
    func dropEntered(info: DropInfo) { targeted = true; hovering?(true) }
    func dropExited(info: DropInfo) { targeted = false; hovering?(false) }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: DraggedFiles.operation(onto: folder)) }
    func performDrop(info: DropInfo) -> Bool { targeted = false; hovering?(false); return workspace.drop(DraggedFiles.all, onto: folder) }
}
/// The files being dragged right now, read straight from the drag so the answer is there at once.
@MainActor enum DraggedFiles {
    private static var board: NSPasteboard { NSPasteboard(name: .drag) }
    static var first: URL? { board.string(forType: .fileURL).flatMap { URL(string: $0)?.standardizedFileURL } }
    static var all: [URL] { ((board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []).map(\.standardizedFileURL) }
    static func isFolder(_ url: URL) -> Bool { url.hasDirectoryPath && url.pathExtension != "app" || DirectoryListing.linkTarget(of: url)?.hasDirectoryPath == true }
    static func operation(onto folder: URL) -> DropOperation {
        guard let first, first.path != folder.path, !folder.path.hasPrefix(first.path + "/") else { return .forbidden }
        let move = Workspace.movesOnDrop(first, onto: folder)
        return move && first.deletingLastPathComponent().path == folder.path ? .forbidden : move ? .move : .copy
    }
}

// MARK: - Tabs

private struct PaneTabs: View {
    let workspace: Workspace
    let pane: BrowserPane
    let active: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(alignment: .bottom, spacing: -6) {
                        ForEach(pane.tabs) { tab in
                            PaneTab(workspace: workspace, pane: pane, tab: tab, current: tab.id == pane.activeID, active: active)
                                .zIndex(tab.id == pane.activeID ? 2 : 1)
                        }
                    }
                    .padding(.horizontal, 6)
                }
                .scrollIndicators(.hidden)
                .onChange(of: pane.activeID) { proxy.scrollTo(pane.activeID) }
            }
            Button { workspace.activate(pane.tab); pane.add() } label: {
                Image(systemName: "plus")
                    .font(.ui(10.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: zoomed(24), height: zoomed(22))
                    .skeuoRaised(cornerRadius: 5.5)
            }
            .buttonStyle(.press)
            .padding(.trailing, 8)
            .padding(.bottom, 5)
            .help("New tab (⌘T)")
            .accessibilityLabel("New tab")
        }
        .padding(.top, 6)
        .background {
            ZStack(alignment: .bottom) {
                LinearGradient(colors: [SkeuoTokens.troughTop(scheme), SkeuoTokens.troughBottom(scheme)], startPoint: .top, endPoint: .bottom)
                // Recessed top inner shadow inside the tab trough
                VStack {
                    LinearGradient(colors: [Color.black.opacity(scheme == .dark ? 0.55 : 0.16), .clear], startPoint: .top, endPoint: .bottom).frame(height: 4)
                    Spacer()
                }
                // Crisp bottom seam under inactive tabs (bridged over by the active physical tab)
                Rectangle().fill(SkeuoTokens.bottomSeam(scheme)).frame(height: 1)
            }
        }
    }
}

private struct PaneTab: View {
    let workspace: Workspace
    let pane: BrowserPane
    let tab: BrowserTab
    let current: Bool
    let active: Bool
    @Environment(\.colorScheme) private var scheme
    @State private var springing: Task<Void, Never>?

    var body: some View {
        let theme = AppTheme.shared, name = tab.url.displayName
        HStack(spacing: zoomed(6)) {
            Button { pane.activeID = tab.id; workspace.activate(tab); workspace.focusFiles() } label: {
                HStack(spacing: zoomed(5)) {
                    FileIcon(url: tab.url, size: zoomed(14), isDirectory: true)
                        .shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.15), radius: 1, y: 0.5)
                    Text(name)
                        .font(.ui(11.5, weight: current ? .semibold : .medium))
                        .foregroundStyle(current ? .primary : .secondary)
                        .lineLimit(1)
                        .frame(maxWidth: zoomed(200), alignment: .leading)
                        .fixedSize()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if pane.tabs.count > 1 {
                Button { pane.close(tab.id) } label: {
                    Image(systemName: "xmark")
                        .font(.ui(7.5, weight: .bold))
                        .foregroundStyle(current ? .secondary : .tertiary)
                        .frame(width: zoomed(15), height: zoomed(15))
                        .background(Circle().fill(Color.primary.opacity(current ? 0.08 : 0.04)))
                }
                .buttonStyle(.press)
                .help("Close tab (⌘W)")
                .accessibilityLabel("Close \(name)")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .padding(.top, current ? 7 : 5.5)
        .padding(.bottom, current ? 6.5 : 5)
        .background { backdrop(theme) }
        // Holding files over a tab brings it forward, so they can go into a folder inside it.
        .takesFiles(into: tab.url, workspace, cornerRadius: 7) { hovering in
            springing?.cancel()
            guard hovering, !current else { return }
            springing = Task { try? await Task.sleep(for: .milliseconds(700)); if !Task.isCancelled { pane.activeID = tab.id } }
        }
        .help(tab.url.path)
        .contextMenu {
            Button("Duplicate Tab") { workspace.activate(tab); pane.add(tab.url) }
            Button("Add Folder to Favorites…") { workspace.pinToFavorites(tab.url) }
            Button("Copy Folder Path") { workspace.copyPaths(as: .posix, urls: [tab.url]) }
            Divider()
            Button("Close Tab") { pane.close(tab.id) }.disabled(pane.tabs.count <= 1)
            Button("Close Other Tabs") { pane.closeOthers(tab.id) }.disabled(pane.tabs.count <= 1)
            Button("Reopen Closed Tab") { pane.reopenClosed() }.disabled(!pane.canReopen)
        }
    }

    @ViewBuilder private func backdrop(_ theme: AppTheme) -> some View {
        ZStack(alignment: .top) {
            if current {
                // Active physical folder tab: seamlessly merges into breadcrumb deck below
                PhysicalTabShape(topRadius: 8, flare: 7)
                    .fill(LinearGradient(colors: [SkeuoTokens.raisedTop(scheme), SkeuoTokens.deckTop(scheme)], startPoint: .top, endPoint: .bottom))
                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.55 : 0.18), radius: 3.5, x: 0, y: -1)
                // Top glowing accent crown strip for the active pane's current tab
                if active {
                    Capsule()
                        .fill(LinearGradient(colors: [theme.accentColor, theme.accentColor.opacity(0.75)], startPoint: .leading, endPoint: .trailing))
                        .frame(height: 2.5)
                        .padding(.horizontal, 16)
                        .padding(.top, 1.5)
                        .shadow(color: theme.accentColor.opacity(0.65), radius: 3, y: 0.5)
                }
                // Specular top-left-right rim (bottom left open to fuse into deck!)
                PhysicalTabTopRim(topRadius: 8, flare: 7)
                    .stroke(LinearGradient(colors: [SkeuoTokens.topSpecular(scheme), Color.white.opacity(scheme == .dark ? 0.05 : 0.3)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            } else {
                // Inactive physical tab seated in the dark recessed trough
                PhysicalTabShape(topRadius: 7, flare: 6)
                    .fill(LinearGradient(colors: [SkeuoTokens.inactiveTabTop(scheme), SkeuoTokens.inactiveTabBottom(scheme)], startPoint: .top, endPoint: .bottom))
                PhysicalTabTopRim(topRadius: 7, flare: 6)
                    .stroke(Color.white.opacity(scheme == .dark ? 0.06 : 0.45), lineWidth: 0.8)
                // Subtle bottom shadow line so inactive tab stays behind the deck seam
                VStack {
                    Spacer()
                    Rectangle().fill(SkeuoTokens.bottomSeam(scheme)).frame(height: 1).padding(.horizontal, 5)
                }
            }
        }
    }
}

extension URL {
    /// What people call this folder.
    var displayName: String { path == "/" ? "Macintosh HD" : lastPathComponent }
}

// MARK: - Path

private struct PathBar: View {
    let workspace: Workspace
    let pane: BrowserPane
    let tab: BrowserTab
    let active: Bool
    @State private var typing = false

    var body: some View {
        HStack(spacing: zoomed(8)) {
            SkeuoNavRocker(canGoBack: !tab.history.isEmpty, canGoForward: !tab.future.isEmpty,
                onBack: { workspace.activate(tab); tab.back() }, onForward: { workspace.activate(tab); tab.forward() })
            if typing {
                PathField(workspace: workspace, tab: tab) { typing = false; workspace.focusFiles() }
            } else {
                crumbs
                if let real = tab.realLocation { original(real) }
            }
            Button { typing.toggle() } label: {
                Image(systemName: typing ? "xmark" : "character.cursor.ibeam")
                    .font(.ui(10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: zoomed(24), height: zoomed(22))
                    .skeuoRaised(cornerRadius: 6, pressed: typing)
            }
            .buttonStyle(.press)
            .help(typing ? "Cancel (Esc)" : "Type a path (⇧⌘G)")
            .accessibilityLabel(typing ? "Cancel typing a path" : "Type a path")
        }
        .onChange(of: tab.url.path) { typing = false }
        .onChange(of: tab.id) { typing = false }
        .onChange(of: workspace.fieldRequest, initial: true) {
            guard active, workspace.fieldRequest == .path else { return }
            workspace.fieldRequest = nil; typing = true
        }
    }

    /// The folder on screen is reached through a link. Says where it really is, and goes there.
    private func original(_ real: URL) -> some View {
        Button { workspace.activate(tab); tab.navigate(real) } label: {
            Image(systemName: "arrow.turn.down.right")
                .font(.ui(10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: zoomed(24), height: zoomed(22))
                .skeuoRaised(cornerRadius: 6)
        }
        .buttonStyle(.press)
        .help("This is a link. Go to the original:\n\(PathFormatter.format(real, as: .tilde))")
        .accessibilityLabel("Go to the original folder")
        .contextMenu { Button("Copy Real Path") { workspace.copyPaths(as: .posix, urls: [real]) } }
    }

    private struct Crumb: Identifiable { let url: URL; let symbol: String?; let title: String?; var id: String { url.path } }
    private static let home = FileManager.default.homeDirectoryForCurrentUser.path
    /// Inside the home folder "Users" says nothing, so the disk and the home folder stand side by side.
    private var trail: [Crumb] {
        var folders: [URL] = [], cursor = tab.url
        while cursor.path != "/" && folders.count < 40 { folders.insert(cursor, at: 0); cursor.deleteLastPathComponent() }
        let insideHome = tab.url.path == Self.home || tab.url.path.hasPrefix(Self.home + "/")
        if insideHome { folders.removeAll { $0.path == "/Users" } }
        let disk = Crumb(url: URL(fileURLWithPath: "/"), symbol: "internaldrive", title: folders.isEmpty ? "Macintosh HD" : nil)
        return [disk] + folders.map { Crumb(url: $0, symbol: $0.path == Self.home ? "house.fill" : nil, title: $0.lastPathComponent) }
    }
    private var crumbs: some View {
        let trail = trail, last = trail.last?.id
        return ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    ForEach(trail) { crumb in
                        HStack(spacing: 1) {
                            button(crumb, isLast: crumb.id == last)
                            if crumb.id != last { SiblingFolderChevron(directory: crumb.url) { workspace.activate(tab); tab.navigate($0, keepingColumnRoot: true) } }
                        }
                        .id(crumb.id)
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(.trailing)
            // The button to a link's original arrives later and takes some of the room.
            .onChange(of: [last, tab.realLocation?.path]) { Task { @MainActor in await Task.yield(); proxy.scrollTo(last, anchor: .trailing) } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { typing = true }
    }
    private func button(_ crumb: Crumb, isLast: Bool) -> some View {
        Button { workspace.activate(tab); tab.navigate(crumb.url, keepingColumnRoot: true) } label: {
            HStack(spacing: zoomed(4)) {
                if let symbol = crumb.symbol { Image(systemName: symbol).font(.ui(10)) }
                if let title = crumb.title { Text(title).font(.ui(11.5, weight: isLast ? .semibold : .medium)).lineLimit(1) }
            }
            .padding(.horizontal, zoomed(8))
            .frame(height: zoomed(22))
            // Color marks the pane the keyboard is in.
            .foregroundStyle(isLast && active ? .white : .primary.opacity(0.9))
            .modifier(BreadcrumbCapStyle(isLast: isLast && active, accent: Color(nsColor: AppTheme.shared.selectionColor)))
        }
        .buttonStyle(.press)
        .accessibilityLabel(crumb.url.displayName)
        .takesFiles(into: crumb.url, workspace)
        .help(isLast ? "Double-click beside the path to type one (⇧⌘G)" : crumb.url.path)
        .contextMenu {
            Button("Open in New Tab") { workspace.activate(tab); pane.add(crumb.url) }
            if workspace.dual { Button("Open in Other Pane") { workspace.activate(tab); workspace.other.tab.navigate(crumb.url) } }
            Button("Add to Favorites…") { workspace.pinToFavorites(crumb.url) }
            Divider()
            Button("Copy Path") { workspace.copyPaths(as: .posix, urls: [crumb.url]) }
            Button("Copy Path from Home (~/)") { workspace.copyPaths(as: .tilde, urls: [crumb.url]) }
            Button("Open in Terminal") { workspace.terminal(at: crumb.url) }
        }
    }
}

/// Type or paste a path. Tab completes folder names, as in a shell.
private struct PathField: View {
    let workspace: Workspace
    let tab: BrowserTab
    let done: () -> Void
    @State private var path = ""
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: zoomed(6)) {
            TextField("Path", text: $path, prompt: Text("~/Sites/…"))
                .textFieldStyle(.plain)
                .font(.ui(11.5, design: .monospaced))
                .focused($focused)
                .onSubmit(go)
                .onKeyPress(.tab) { complete(); return .handled }
                .onExitCommand(perform: done)
                .onChange(of: path) { problem = nil }
            if let problem { Text(problem).font(.ui(11)).foregroundStyle(.orange).lineLimit(1).layoutPriority(1) }
            Button("Go", action: go).controlSize(.small).buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, zoomed(8))
        .frame(height: zoomed(26))
        .skeuoRecessed(cornerRadius: 6)
        .onAppear {
            path = PathFormatter.format(tab.url, as: .tilde)
            if !path.hasSuffix("/") { path += "/" }
            focused = true
            // Ready to add to, rather than selected and replaced by the first key.
            DispatchQueue.main.async { (NSApp.keyWindow?.firstResponder as? NSTextView)?.moveToEndOfDocument(nil) }
        }
    }
    private func go() {
        if ServerAddress.isServer(path) { workspace.activate(tab); done(); workspace.connect(to: path); return }
        guard let target = TypedPath.resolve(path, from: tab.url) else { return }
        Task {
            let kind = await Task.detached(priority: .userInitiated) { TypedPath.kind(of: target) }.value
            workspace.activate(tab)
            switch kind {
            case .folder: tab.navigate(target); done()
            case .file: tab.navigate(target.deletingLastPathComponent(), selecting: [target]); done()
            case .missing: problem = "Nothing at that path"
            }
        }
    }
    private func complete() {
        let typed = path, folder = tab.url
        Task {
            let next = await Task.detached(priority: .userInitiated) { TypedPath.complete(typed, from: folder) }.value
            guard path == typed else { return }
            if let next { path = next; DispatchQueue.main.async { (NSApp.keyWindow?.firstResponder as? NSTextView)?.moveToEndOfDocument(nil) } } else { NSSound.beep() }
        }
    }
}

/// Paths as people type and paste them: with `~`, quotes, `file://`, shell escapes, or relative to the folder on screen.
enum TypedPath {
    enum Kind { case folder, file, missing }
    static func resolve(_ text: String, from folder: URL) -> URL? {
        var path = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.count > 1, let quote = path.first, quote == "'" || quote == "\"", path.last == quote { path = String(path.dropFirst().dropLast()) }
        guard !path.isEmpty else { return nil }
        if path.hasPrefix("file://") { return URL(string: path) }
        if path.contains("\\"), !FileManager.default.fileExists(atPath: (path as NSString).expandingTildeInPath) {
            path = path.replacingOccurrences(of: "\\\\(.)", with: "$1", options: .regularExpression)
        }
        path = (path as NSString).expandingTildeInPath
        return (path.hasPrefix("/") ? URL(fileURLWithPath: path) : folder.appendingPathComponent(path)).standardizedFileURL
    }
    static func kind(of url: URL) -> Kind {
        var folder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &folder) else { return .missing }
        return folder.boolValue && !NSWorkspace.shared.isFilePackage(atPath: url.path) ? .folder : .file
    }
    /// The typed path with its last part finished as far as it can be. Nil when nothing matches.
    static func complete(_ text: String, from folder: URL) -> String? {
        let cut = text.lastIndex(of: "/").map { text.index(after: $0) } ?? text.startIndex
        let before = String(text[..<cut]), start = String(text[cut...])
        guard !text.isEmpty, let parent = before.isEmpty ? folder : resolve(before, from: folder) else { return nil }
        let names = ((try? DirectoryListing.children(of: parent, includeHidden: start.hasPrefix("."), keys: [])) ?? [])
            .filter { kind(of: $0.url) == .folder }.map(\.url.lastPathComponent)
            .filter { $0.range(of: start, options: [.anchored, .caseInsensitive]) != nil }
        guard let first = names.first else { return nil }
        if names.count == 1 { return before + first + "/" }
        let shared = names.dropFirst().reduce(first) { $0.commonPrefix(with: $1, options: .caseInsensitive) }
        return shared.count > start.count ? before + shared : nil
    }
    /// The folder itself when the path names one, then the folders it could still become.
    static func suggestions(for text: String, from folder: URL) -> [URL] {
        guard let whole = resolve(text, from: folder) else { return [] }
        let inside = text.hasSuffix("/") || text == "~", parent = inside ? whole : whole.deletingLastPathComponent(), start = inside ? "" : whole.lastPathComponent
        let folders = ((try? DirectoryListing.children(of: parent, includeHidden: start.hasPrefix("."), keys: [])) ?? []).map(\.url)
            .filter { start.isEmpty || $0.lastPathComponent.range(of: start, options: [.anchored, .caseInsensitive]) != nil }
            .filter { kind(of: $0) == .folder }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        let exact = kind(of: whole) == .folder ? [whole] : []
        return Array((exact + folders.filter { $0.path != whole.path }).prefix(60))
    }
}

private struct SiblingFolderChevron: View {
    let directory: URL
    let onSelect: (URL) -> Void
    @State private var subfolders: [URL] = []

    var body: some View {
        Menu {
            if subfolders.isEmpty { Text("No folders") }
            ForEach(subfolders, id: \.self) { folder in
                Button { onSelect(folder) } label: { Label(folder.lastPathComponent, systemImage: "folder") }
            }
        } label: {
            Image(systemName: "chevron.right")
                .font(.ui(8.5, weight: .semibold))
                .foregroundStyle(.tertiary)
                .frame(width: zoomed(14), height: zoomed(18))
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.press)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Folders in \(directory.displayName)")
        .accessibilityLabel("Folders in \(directory.displayName)")
        .task(id: directory.path) {
            let directory = directory
            let found = await Task.detached(priority: .utility) {
                ((try? DirectoryListing.children(of: directory, includeHidden: false, keys: [])) ?? []).map(\.url)
                    .filter { TypedPath.kind(of: $0) == .folder }
                    .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            }.value
            if !Task.isCancelled { subfolders = Array(found.prefix(60)) }
        }
    }
}

// MARK: - Filter, sort and view

private struct PaneControls: View {
    let workspace: Workspace
    @Bindable var tab: BrowserTab
    let active: Bool
    let wide: Bool
    @FocusState private var filtering: Bool

    var body: some View {
        HStack(spacing: zoomed(8)) {
            HStack(spacing: zoomed(5)) {
                Image(systemName: "line.3.horizontal.decrease").font(.ui(10.5)).foregroundStyle(.secondary)
                TextField("Filter", text: $tab.filter)
                    .textFieldStyle(.plain)
                    .font(.ui(11.5))
                    .focused($filtering)
                    .onSubmit { workspace.focusFiles() }
                    .onKeyPress(.downArrow) { workspace.focusFiles(); return .handled }
                    .onExitCommand { if tab.filter.isEmpty { workspace.focusFiles() } else { tab.filter = "" } }
                if !tab.filter.isEmpty {
                    Button { tab.filter = "" } label: { Image(systemName: "xmark.circle.fill").font(.ui(11)).foregroundStyle(.secondary) }
                        .buttonStyle(.press).help("Clear filter").accessibilityLabel("Clear filter")
                }
            }
            .padding(.horizontal, zoomed(8))
            .frame(height: zoomed(24))
            .skeuoRecessed(cornerRadius: 6.5)
            .frame(width: wide ? zoomed(170) : nil)
            .help("Show only matching names. * and ? match whole names. (⌥⌘F)")

            Menu {
                ArrangementMenu(workspace: workspace, tab: tab)
            } label: {
                HStack(spacing: zoomed(4)) {
                    Image(systemName: tab.ascending ? "arrow.up" : "arrow.down").font(.ui(9.5, weight: .semibold))
                    Text(tab.sort.rawValue).font(.ui(11, weight: .medium))
                }
                .padding(.horizontal, zoomed(8))
                .frame(height: zoomed(24))
            }
            // The borderless style would ignore the label's height.
            .menuStyle(.button)
            .buttonStyle(.press)
            .menuIndicator(.hidden)
            .fixedSize()
            .skeuoRaised(cornerRadius: 6)
            .help("Sort and arrange")

            SkeuoViewSwitcher(selection: Binding(get: { tab.viewMode }, set: { tab.viewMode = $0 }), accent: active ? Color(nsColor: AppTheme.shared.selectionColor) : Color(white: 0.45)) {
                workspace.activate(tab); workspace.focusFiles()
            }
            ViewOptionsButton(workspace: workspace, tab: tab, active: active)
        }
        .onChange(of: tab.filter) { workspace.activate(tab) }
        .onChange(of: workspace.fieldRequest, initial: true) {
            guard active, workspace.fieldRequest == .filter else { return }
            workspace.fieldRequest = nil; filtering = true
        }
    }
}

/// Sorting and arranging, for the pane's menu and the menu bar.
struct ArrangementMenu: View {
    let workspace: Workspace
    let tab: BrowserTab
    private func choice<Value>(_ path: ReferenceWritableKeyPath<BrowserTab, Value>) -> Binding<Value> {
        Binding(get: { tab[keyPath: path] }, set: { workspace.activate(tab); tab[keyPath: path] = $0 })
    }
    var body: some View {
        Picker("Sort By", selection: choice(\.sort)) { ForEach(BrowserSort.alphabetical, id: \.self) { Text($0.menuTitle).tag($0) } }.pickerStyle(.inline)
        Picker("Order", selection: choice(\.ascending)) { Text("Ascending").tag(true); Text("Descending").tag(false) }.pickerStyle(.inline)
        Divider()
        Toggle("Folders First", isOn: choice(\.foldersFirst))
        Toggle("Group List by Kind", isOn: choice(\.groupListByKind))
        Toggle("Show Hidden Files", isOn: Binding(get: { tab.showHidden }, set: { _ in workspace.activate(tab); tab.toggleHidden() }))
        if tab.viewMode == .list {
            Menu("List Columns") {
                let options = ViewOptions.shared
                ForEach(ListColumnID.alphabetical) { column in
                    Toggle(column.menuTitle, isOn: Binding(get: { options.listColumns.contains(column) }, set: { _ in options.toggleListColumn(column) }))
                }
                Divider()
                Button("Reset Columns") { options.resetListColumns() }
            }
        }
        Divider()
        Toggle("Always Open This Folder This Way", isOn: Binding(get: { tab.remembersFolderView }, set: { tab.remembersFolderView = $0 }))
    }
}

// MARK: - Files

struct PaneContents: View {
    let workspace: Workspace
    let tab: BrowserTab
    let active: Bool

    var body: some View {
        let options = ViewOptions.shared, commands = FileCommands(workspace: workspace, tab: tab, folder: tab.url)
        let requests = ViewRequests(wantsFocus: active, focus: active ? workspace.focusRevision : 0, reveal: tab.revealRevision, rename: tab.renameRequest)
        // Messages lie over the files instead of replacing them, so the keyboard stays where it was.
        ZStack {
            switch tab.viewMode {
            case .columns:
                ColumnBrowserView(workspace: workspace, tab: tab, active: active).id(tab.id)
            case .list:
                FileRows(items: tab.visible, selection: tab.selection, look: FileLook(options.list, git: tab.git), commands: commands, requests: requests,
                    order: tab.order, grouped: tab.groupListByKind, columns: options.listColumns,
                    expanded: tab.expandedFolders, expandedChildren: tab.expandedChildren, loadingExpanded: tab.loadingExpanded, expansionRevision: tab.expansionRevision)
            case .icons:
                FileGrid(items: tab.visible, selection: tab.selection, look: FileLook(options.grid, git: tab.git), commands: commands, requests: requests)
            }
            if tab.viewMode != .columns { FolderMessage(workspace: workspace, tab: tab, listing: tab) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: "\(tab.id)|\(tab.url.path)|\(tab.reloadRevision)|\(tab.recheckRevision)") { await tab.followGit() }
    }
}

/// Why there is nothing to see, and what to do about it. `listing` is a column's own listing in Column View.
struct FolderMessage: View {
    let workspace: Workspace
    let tab: BrowserTab
    let listing: BrowserTab
    var compact = false

    var body: some View {
        if let problem = listing.problem {
            message("folder.badge.questionmark", "Can’t open this folder", problem.message) {
                Button("Try Again") { listing.refresh() }
                if problem.needsAccess {
                    Button("Open Privacy Settings") { if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(url) } }
                } else if tab.canGoUp { Button("Enclosing Folder") { workspace.activate(tab); tab.goUp() } }
            }
        } else if listing.slow {
            ProgressView().controlSize(.small)
        } else if listing.visible.isEmpty && !listing.loading {
            if listing.filter.isEmpty {
                message("folder", "This folder is empty", listing.showHidden ? "Drop files here to add them." : "Drop files here to add them. Hidden files aren’t shown.") {}
            } else {
                message("line.3.horizontal.decrease", "No names match “\(listing.filter)”", listing.items.count == 1 ? "1 item is hidden by the filter." : "\(listing.items.count) items are hidden by the filter.") {
                    Button("Clear Filter") { tab.filter = "" }
                }
            }
        }
    }
    private func message(_ symbol: String, _ title: String, _ detail: String, @ViewBuilder _ actions: () -> some View) -> some View {
        VStack(spacing: zoomed(compact ? 6 : 8)) {
            Group {
                Image(systemName: symbol).font(.ui(compact ? 20 : 34, weight: .light)).foregroundStyle(.tertiary)
                Text(title).font(.ui(compact ? 12 : 15, weight: .semibold)).foregroundStyle(.secondary)
                Text(detail).font(.ui(compact ? 11 : 12)).foregroundStyle(.secondary)
            }
            // Clicks and drops go through to the folder behind.
            .allowsHitTesting(false)
            HStack { actions() }.controlSize(compact ? .small : .regular).padding(.top, 2)
        }
        .multilineTextAlignment(.center)
        .padding(zoomed(12))
        .frame(maxWidth: zoomed(380))
    }
}

// MARK: - Footer

private struct PaneFooter: View {
    let workspace: Workspace
    let tab: BrowserTab
    let active: Bool

    var body: some View {
        HStack(spacing: zoomed(8)) {
            Text(summary).lineLimit(1)
            Spacer(minLength: 0)
            if tab.slow { ProgressView().controlSize(.mini) }
            if workspace.dual && active {
                Text("ACTIVE")
                    .font(.ui(9, weight: .bold))
                    .tracking(0.8)
                    .padding(.horizontal, zoomed(5))
                    .padding(.vertical, 1.5)
                    .background(AppTheme.shared.accentColor.opacity(0.18), in: .rect(cornerRadius: 4))
                    .foregroundStyle(AppTheme.shared.accentColor)
            }
            ItemSizeSlider(mode: tab.viewMode).frame(width: zoomed(96))
        }
        .font(.ui(11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, zoomed(10))
        .frame(height: zoomed(25))
        .background(.bar)
    }
    private var summary: String {
        let count = tab.visible.count, chosen = tab.selected
        let all = tab.filter.isEmpty ? (count == 1 ? "1 item" : "\(count) items") : "\(count) of \(tab.items.count) items"
        guard !chosen.isEmpty else { return all }
        let files = chosen.filter { !$0.directory }, size = files.reduce(Int64(0)) { $0 + $1.size }
        return (tab.viewMode == .columns ? "\(chosen.count) selected" : "\(chosen.count) of \(all) selected")
            + (files.isEmpty ? "" : " · " + ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
    }
}
