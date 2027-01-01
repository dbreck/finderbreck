import SwiftUI
import AppKit
import FinderBreckCore

/// A menu item that runs a closure.
final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, symbol: String? = nil, enabled: Bool = true, checked: Bool = false, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self; isEnabled = enabled; state = checked ? .on : .off
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func fire() { run() }
}

extension NSMenu {
    func add(_ title: String, symbol: String? = nil, enabled: Bool = true, checked: Bool = false, _ run: @escaping () -> Void) {
        addItem(ActionItem(title, symbol: symbol, enabled: enabled, checked: checked, run))
    }
    func addMenu(_ title: String, symbol: String? = nil, _ fill: (NSMenu) -> Void) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: ""), menu = NSMenu()
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        menu.autoenablesItems = false; fill(menu)
        item.submenu = menu; addItem(item)
    }
    func addDivider() { if let last = items.last, !last.isSeparatorItem { addItem(.separator()) } }
}

struct FileTemplate {
    let title: String, name: String, contents: String
    static let all: [FileTemplate] = [
        FileTemplate(title: "Empty Text File", name: "untitled.txt", contents: ""),
        FileTemplate(title: "HTML Page", name: "index.html", contents: "<!doctype html>\n<html lang=\"en\">\n<head>\n  <meta charset=\"utf-8\" />\n  <meta name=\"viewport\" content=\"width=device-width, initial-scale=1\" />\n  <title>Untitled</title>\n</head>\n<body>\n</body>\n</html>\n"),
        FileTemplate(title: "Stylesheet", name: "style.css", contents: ""),
        FileTemplate(title: "React Component", name: "Component.tsx", contents: "export function Component() {\n  return <div />;\n}\n"),
        FileTemplate(title: "JavaScript Module", name: "script.js", contents: ""),
        FileTemplate(title: "PHP File", name: "template.php", contents: "<?php\n"),
        FileTemplate(title: "Markdown Note", name: "notes.md", contents: "# Notes\n\n")
    ]
}

/// What a file view can do with files. List, Columns and Icons share it, so menus, keys and drops behave the same in all three.
@MainActor struct FileCommands {
    let workspace: Workspace
    let tab: BrowserTab
    /// Where "here" is. In Column View that is the column, which may not be the tab's own folder.
    let folder: URL

    func activate() { workspace.activate(tab) }
    /// `rows` is everything listed beside them.
    func select(_ items: [BrowserItem], among rows: [BrowserItem] = []) {
        activate()
        if tab.viewMode == .columns { tab.focusedColumn = folder; tab.selectInColumn(items, directory: folder, among: rows) }
        else { tab.selection = Set(items.map(\.url)) }
    }
    func open(_ items: [BrowserItem]) {
        guard !items.isEmpty else { return }
        activate()
        // Column View steps into a folder by showing another column.
        if tab.viewMode == .columns, items.count == 1, items[0].browsable {
            tab.selectInColumn(items, directory: folder); tab.focusedColumn = items[0].url
        } else { workspace.open(items) }
    }
    func preview(_ items: [BrowserItem]) {
        guard let first = items.first else { return }
        if !tab.selection.contains(first.url) { select([first]) } else { activate() }
        QuickLook.shared.toggle(workspace)
    }
    func rename(_ items: [BrowserItem]) { workspace.present(.batchRename(items.map(\.url))) }
    func trash(_ items: [BrowserItem]) { activate(); workspace.trash(items, in: tab) }
    func delete(_ items: [BrowserItem]) { activate(); workspace.deletePermanently(items) }

    // MARK: Drops

    static let dropTypes: [NSPasteboard.PasteboardType] = [.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
    static func files(in info: NSDraggingInfo) -> [URL] {
        (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }
    /// Moves within a disk and copies between disks, as everywhere else on the Mac. Option copies, Command moves.
    func dropOperation(_ info: NSDraggingInfo, onto target: URL) -> NSDragOperation {
        let files = Self.files(in: info), allowed = info.draggingSourceOperationMask, flags = NSEvent.modifierFlags
        guard !files.isEmpty else {
            // An image dragged out of a web page has no file yet. The browser writes it where it lands.
            return info.draggingPasteboard.canReadObject(forClasses: [NSFilePromiseReceiver.self]) ? .copy : []
        }
        guard !files.contains(where: { target.path == $0.path || target.path.hasPrefix($0.path + "/") }) else { return [] }
        if flags.contains(.option) { return allowed.contains(.copy) ? .copy : [] }
        if files.allSatisfy({ $0.deletingLastPathComponent().path == target.path }) { return [] }
        if flags.contains(.command) { return allowed.contains(.move) ? .move : [] }
        return allowed.contains(.move) && Self.sameVolume(files[0], target) ? .move : allowed.contains(.copy) ? .copy : []
    }
    static func sameVolume(_ a: URL, _ b: URL) -> Bool {
        var first = stat(), second = stat()
        return lstat(a.path, &first) == 0 && stat(b.path, &second) == 0 && first.st_dev == second.st_dev
    }
    func receive(_ info: NSDraggingInfo, into target: URL) -> Bool {
        let operation = dropOperation(info, onto: target), files = Self.files(in: info)
        guard operation != [] else { return false }
        activate()
        if !files.isEmpty { workspace.drop(files, into: target, move: operation == .move); return true }
        let promises = (info.draggingPasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver]) ?? []
        for promise in promises {
            promise.receivePromisedFiles(atDestination: target, options: [:], operationQueue: .main) { url, error in
                MainActor.assumeIsolated {
                    if let error { workspace.message = error.localizedDescription; return }
                    workspace.note("Saved “\(url.lastPathComponent)”")
                    if tab.url.path == target.path { tab.select(paths: [url.path]); tab.reload() }
                }
            }
        }
        return !promises.isEmpty
    }

    // MARK: Menus

    /// `rename` starts editing the name in place, when the view can.
    func fill(_ menu: NSMenu, for items: [BrowserItem], rename: (() -> Void)? = nil) {
        menu.removeAllItems(); menu.autoenablesItems = false
        if items.isEmpty { fillForFolder(menu) } else { fillForItems(menu, items, rename: rename) }
    }

    private func fillForItems(_ menu: NSMenu, _ items: [BrowserItem], rename: (() -> Void)?) {
        let urls = items.map(\.url), single = items.count == 1 ? items[0] : nil
        let folders = items.allSatisfy(\.browsable), files = items.allSatisfy { !$0.directory }

        menu.add("Open", symbol: "arrow.up.forward.square") { open(items) }
        if folders {
            menu.add(items.count == 1 ? "Open in New Tab" : "Open in New Tabs", symbol: "plus.rectangle.on.rectangle") { activate(); for url in urls { workspace.active.add(url) } }
            if let single, let open = workspace.openInNewWindow { menu.add("Open in New Window", symbol: "macwindow.badge.plus") { activate(); open(single.url) } }
            if let single, workspace.dual { menu.add("Open in Other Pane", symbol: "rectangle.split.2x1") { activate(); workspace.other.tab.navigate(single.url) } }
        }
        let openWith = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
        openWith.submenu = OpenWithMenu(urls) { workspace.message = $0 }; menu.addItem(openWith)
        if let editor = DevAppLauncher.preferred(from: DevAppLauncher.installedEditors(), key: DevAppLauncher.editorKey) {
            menu.add("Open in \(editor.name)", symbol: "chevron.left.forwardslash.chevron.right") { DevAppLauncher.open(urls, in: editor) }
        }
        if let single, single.package { menu.add("Show Package Contents", symbol: "shippingbox") { activate(); workspace.active.tab.navigate(single.url) } }
        if let single, single.link || single.kind == "Alias" { menu.add("Show Original", symbol: "arrow.turn.down.right") { activate(); workspace.showOriginal(of: single) } }
        menu.add("Quick Look", symbol: "eye") { preview(items) }
        menu.add("Get Info", symbol: "info.circle") { if !items.allSatisfy({ tab.selection.contains($0.url) }) { select(items) }; workspace.inspector = true }
        menu.addItem(workspace.shareMenuItem(for: urls))

        menu.addDivider()
        if let single { menu.add("Rename", symbol: "pencil") { if let rename { rename() } else { workspace.renameSingleItem(single) } } }
        else { menu.add("Rename \(items.count) Items…", symbol: "pencil") { self.rename(items) } }
        menu.add("Duplicate", symbol: "plus.square.on.square") { activate(); workspace.duplicate(urls) }
        menu.add("Copy", symbol: "doc.on.doc") { workspace.copyFiles(urls: urls) }
        menu.add("Cut", symbol: "scissors") { workspace.cutFiles(urls: urls) }
        menu.addMenu("Copy Path", symbol: "link") { paths in
            for style in PathCopyFormat.allCases {
                paths.add(style.rawValue) { workspace.copyPaths(as: style, urls: urls) }
                if style == .tilde || style == .relative || style == .stem { paths.addDivider() }
            }
        }
        if workspace.dual {
            menu.add("Copy to Other Pane", symbol: "arrow.right.doc.on.clipboard") { activate(); workspace.drop(urls, into: workspace.other.tab.url, move: false) }
            menu.add("Move to Other Pane", symbol: "arrow.right.square") { activate(); workspace.drop(urls, into: workspace.other.tab.url, move: true) }
        }
        menu.add("New Folder with \(items.count == 1 ? "Item" : "\(items.count) Items")", symbol: "folder.badge.plus") { activate(); workspace.newFolder(in: folder, tab: tab, containing: urls) }

        menu.addDivider()
        let images = items.filter { FileFacts.rasterExtensions.contains($0.ext) }
        if !images.isEmpty {
            menu.add("Convert or Optimize Images…", symbol: "photo.on.rectangle") { workspace.present(.convert(ImageConversionRequest(urls: images.map(\.url), destination: folder))) }
        }
        let videos = items.filter { FileFacts.convertibleVideoExtensions.contains($0.ext) }
        if !videos.isEmpty {
            menu.add(videos.count == 1 ? "Convert Video…" : "Convert Videos…", symbol: "film") { workspace.present(.convertVideo(VideoConversionRequest(urls: videos.map(\.url), destination: folder))) }
        }
        if files && items.count == 2 { menu.add("Compare These Files…", symbol: "square.split.2x1") { workspace.present(.compareFiles(urls[0], urls[1])) } }
        let archives = items.allSatisfy { item in !item.directory && [".zip", ".tar", ".tgz", ".tbz2", ".tar.gz", ".tar.bz2"].contains { item.name.lowercased().hasSuffix($0) } }
        if archives { menu.add("Extract Here…", symbol: "archivebox") { workspace.present(.archive(ArchiveRequest(urls: urls, destination: folder, extract: true))) } }
        menu.add(items.count == 1 ? "Compress…" : "Compress Each…", symbol: "archivebox") { workspace.present(.archive(ArchiveRequest(urls: urls, destination: folder))) }
        if items.count > 1 { menu.add("Compress Into One ZIP…", symbol: "archivebox.fill") { workspace.present(.archive(ArchiveRequest(urls: urls, destination: folder, combined: true))) } }
        if let single, !single.directory { menu.add("Edit as Text…", symbol: "text.cursor") { workspace.present(.edit(TextEditorRequest(url: single.url))) } }
        if let single, single.browsable { menu.add("Add to Favorites…", symbol: "star") { workspace.pinToFavorites(single.url) } }
        menu.add("Permissions…", symbol: "lock") { workspace.present(.permissions(urls)) }
        menu.addMenu("More", symbol: "ellipsis") { more in
            let other = workspace.dual ? workspace.other.tab.url : nil
            if let single, images.count == 1 { more.add("Set as Desktop Picture") { workspace.setDesktopPicture(single.url) }; more.addDivider() }
            more.add("Make Alias") { activate(); workspace.createAliases(of: urls) }
            more.add("Make Symbolic Link") { activate(); workspace.createLinks(to: urls, in: folder) }
            if let single, !single.directory {
                more.add("Edit Bytes (Hex)…") { workspace.present(.edit(TextEditorRequest(url: single.url, hex: true))) }
                more.add("Checksums…") { workspace.present(.analysis(AnalysisRequest(url: single.url, mode: .checksum))) }
            }
            if let single, single.browsable { more.add("Folder Size…") { workspace.present(.analysis(AnalysisRequest(url: single.url, mode: .size))) } }
            guard let other else { return }
            more.addDivider()
            more.add("Make Alias in Other Pane") { activate(); workspace.createAliases(of: urls, in: other) }
            more.add("Make Symbolic Link in Other Pane") { activate(); workspace.createLinks(to: urls, in: other) }
            more.add("Compress to Other Pane…") { workspace.present(.archive(ArchiveRequest(urls: urls, destination: other))) }
            if archives { more.add("Extract to Other Pane…") { workspace.present(.archive(ArchiveRequest(urls: urls, destination: other, extract: true))) } }
            if !images.isEmpty { more.add("Convert Images to Other Pane…") { workspace.present(.convert(ImageConversionRequest(urls: images.map(\.url), destination: other))) } }
            if !videos.isEmpty { more.add("Convert Videos to Other Pane…") { workspace.present(.convertVideo(VideoConversionRequest(urls: videos.map(\.url), destination: other))) } }
        }

        menu.addDivider()
        menu.addItem(tagRow(for: items))
        menu.add("Tags…", symbol: "tag") { workspace.present(.tags(urls)) }

        menu.addDivider()
        menu.add("Show in Apple Finder", symbol: "macwindow") { DefaultFileBrowserManager.revealInAppleFinder(urls) }
        menu.addDivider()
        menu.add("Move to Trash", symbol: "trash") { trash(items) }
        // Hold Option for the one that can't be undone.
        let forever = ActionItem("Delete Immediately…", symbol: "trash.slash") { delete(items) }
        forever.keyEquivalentModifierMask = .option; forever.isAlternate = true
        menu.addItem(forever)
    }

    private func fillForFolder(_ menu: NSMenu) {
        menu.add("New Folder", symbol: "folder.badge.plus") { activate(); workspace.newFolder(in: folder, tab: tab) }
        menu.addMenu("New File", symbol: "doc.badge.plus") { files in
            for template in FileTemplate.all { files.add("\(template.title) (\(template.name))") { activate(); workspace.newFile(template, in: folder, tab: tab) } }
        }
        menu.add("Paste", symbol: "doc.on.clipboard", enabled: Workspace.canPaste) { activate(); workspace.pasteFilesSmart(into: folder) }
        menu.addDivider()
        if let editor = DevAppLauncher.preferred(from: DevAppLauncher.installedEditors(), key: DevAppLauncher.editorKey) {
            menu.add("Open Folder in \(editor.name)", symbol: "chevron.left.forwardslash.chevron.right") { DevAppLauncher.open([folder], in: editor) }
        }
        menu.add("Open in Terminal", symbol: "terminal") { workspace.terminal(at: folder) }
        menu.add("Copy Folder Path", symbol: "link") { workspace.copyPaths(as: .posix, urls: [folder]) }
        menu.add("Add to Favorites…", symbol: "star") { workspace.pinToFavorites(folder) }
        menu.addDivider()
        menu.addMenu("Sort By", symbol: "arrow.up.arrow.down") { sorts in
            for sort in BrowserSort.alphabetical { sorts.add(sort.menuTitle, checked: tab.sort == sort) { activate(); tab.sort = sort } }
            sorts.addDivider()
            sorts.add("Ascending", checked: tab.ascending) { activate(); tab.ascending = true }
            sorts.add("Descending", checked: !tab.ascending) { activate(); tab.ascending = false }
            sorts.addDivider()
            sorts.add("Folders First", checked: tab.foldersFirst) { activate(); tab.foldersFirst.toggle() }
        }
        menu.add(tab.showHidden ? "Hide Hidden Files" : "Show Hidden Files", symbol: tab.showHidden ? "eye.slash" : "eye") { activate(); tab.toggleHidden() }
        menu.add("View Options", symbol: "slider.horizontal.3") { activate(); workspace.showingViewOptions = true }
        menu.addDivider()
        menu.add("Show in Apple Finder", symbol: "macwindow") { DefaultFileBrowserManager.revealInAppleFinder([folder]) }
    }

    /// One click adds or removes a color. The full editor stays one item below.
    private func tagRow(for items: [BrowserItem]) -> NSMenuItem {
        let colors: [FileTags.Color] = [.red, .orange, .yellow, .green, .blue, .purple, .gray]
        let row = NSMenuItem(title: "Color Tags", action: nil, keyEquivalent: "")
        let shared = colors.filter { color in items.allSatisfy { $0.tagColors.contains(color) } }
        let palette = NSMenu.palette(colors: colors.map(\.nsColor), titles: colors.map(\.title)) { menu in
            let chosen = Set(menu.selectedItems.compactMap { item in menu.items.firstIndex(of: item).map { colors[$0] } })
            guard let changed = colors.first(where: { chosen.contains($0) != shared.contains($0) }) else { return }
            workspace.toggleTag(changed, on: items.map(\.url), adding: chosen.contains(changed))
        }
        palette.selectionMode = .selectAny
        palette.selectedItems = colors.indices.filter { shared.contains(colors[$0]) }.map { palette.items[$0] }
        row.submenu = palette
        return row
    }
}

/// "Open With", built only when it is about to be shown: asking for every app's name and icon is slow.
@MainActor final class OpenWithMenu: NSMenu, NSMenuDelegate {
    private let filler = OpenWithNSMenuDelegate()
    init(_ urls: [URL], onError: @escaping (String) -> Void) {
        super.init(title: "Open With")
        filler.urls = urls; filler.onError = onError
        delegate = filler
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
