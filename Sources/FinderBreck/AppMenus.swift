import SwiftUI
import AppKit
import FinderBreckCore

private struct BrowserWorkspaceKey: FocusedValueKey { typealias Value = Workspace }
extension FocusedValues {
    var browserWorkspace: Workspace? {
        get { self[BrowserWorkspaceKey.self] }
        set { self[BrowserWorkspaceKey.self] = newValue }
    }
}

/// True while the keyboard belongs to a text field or the terminal. ⌘⌫ and ⌘C mean something else there.
@MainActor private var typing: Bool {
    guard let responder = NSApp.keyWindow?.firstResponder else { return false }
    return responder is NSText || NSStringFromClass(type(of: responder)).contains("Terminal")
}
/// Passes an editing command to whatever has the keyboard. False when nothing wanted it.
@MainActor @discardableResult private func edit(_ action: Selector) -> Bool { NSApp.sendAction(action, to: nil, from: nil) }

extension Workspace {
    /// Something is in front of the files, so file commands must not reach the selection behind it.
    var covered: Bool { sheet != nil || showingPalette || message != nil }
}

struct BrowserCommands: Commands {
    let workspace: Workspace?
    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { UpdateChecker.shared.checkManually() }
            DefaultBrowserMenuItem()
        }
        CommandGroup(after: .newItem) { if let workspace { FileMenu(workspace: workspace) } }
        CommandGroup(replacing: .saveItem) { CloseMenu(workspace: workspace) }
        CommandGroup(replacing: .undoRedo) { UndoMenu(workspace: workspace) }
        CommandGroup(replacing: .pasteboard) { EditMenu(workspace: workspace) }
        CommandGroup(before: .toolbar) { if let workspace { ViewMenu(workspace: workspace); Divider() } }
        CommandGroup(after: .toolbar) { ToolbarDisplayMenu(workspace: workspace) }
        CommandGroup(replacing: .help) { HelpMenu() }
        CommandMenu("Go") { if let workspace { GoMenu(workspace: workspace) } }
        CommandMenu("Tools") { if let workspace { ToolsMenuItems(workspace: workspace) } }
    }
}

// Each menu is its own view, so it follows only what it shows.

/// The same switch as in Settings, checked while it is on.
private struct DefaultBrowserMenuItem: View {
    private let browser = DefaultFileBrowserManager.shared
    var body: some View { Toggle("Use as Default File Browser", isOn: Binding(get: { browser.isDefaultFileBrowser }, set: { browser.makeDefault($0) })) }
}
private struct FileMenu: View {
    let workspace: Workspace
    var body: some View {
        let tab = workspace.active.tab, some = tab.hasSelection
        Group {
            Button("New Tab") { workspace.active.add(); workspace.focusFiles() }.keyboardShortcut("t")
            Button("New Folder") { workspace.newFolder(in: tab.url, tab: tab) }.keyboardShortcut("n", modifiers: [.command, .shift])
            Button("New Folder with Selection") { workspace.newFolder(in: tab.selected.first?.url.deletingLastPathComponent() ?? tab.url, tab: tab, containing: tab.selected.map(\.url)) }
                .keyboardShortcut("n", modifiers: [.command, .control]).disabled(!some)
            Menu("New File") { ForEach(FileTemplate.all, id: \.name) { template in Button("\(template.title) (\(template.name))") { workspace.newFile(template, in: tab.url, tab: tab) } } }
            Divider()
            Button("Open") { workspace.open(tab.selected) }.keyboardShortcut("o").disabled(!some)
            Button("Open in New Window") { workspace.openInNewWindow?(tab.selected.first { $0.browsable }?.url ?? tab.url) }
            Button("Open Folder…") { workspace.chooseFolder() }.keyboardShortcut("o", modifiers: [.command, .shift])
            Button("Quick Look") { QuickLook.shared.toggle(workspace) }.keyboardShortcut("y").disabled(!some)
            Button("Get Info") { workspace.inspector.toggle() }.keyboardShortcut("i")
            Button("Share…") { workspace.share(tab.selected.map(\.url)) }.disabled(!some)
            Button("Duplicate") { workspace.duplicate(tab.selected.map(\.url)) }.keyboardShortcut("d").disabled(!some)
            Button("Add to Favorites…") { workspace.pinToFavorites(tab.selected.first { $0.browsable }?.url ?? tab.url) }.keyboardShortcut("t", modifiers: [.command, .control])
        }
        .disabled(workspace.covered)
        Group {
            Divider()
            Button("Move to Trash") { if typing { edit(#selector(NSResponder.deleteToBeginningOfLine(_:))) } else { workspace.trashSelection() } }
                .keyboardShortcut(.delete).disabled(!some)
            Button("Delete Immediately…") { if !typing { workspace.deleteSelectionPermanently() } }
                .keyboardShortcut(.delete, modifiers: [.command, .option]).disabled(!some)
            Button("Open Trash…") { workspace.present(.trash) }
            Button("Empty Trash…") { if !typing { workspace.emptyTrash() } }.keyboardShortcut(.delete, modifiers: [.command, .shift])
            Divider()
            Button("Eject") { workspace.ejectCurrent() }.keyboardShortcut("e").disabled(!(tab.selected.first?.url ?? tab.url).path.hasPrefix("/Volumes/"))
        }
        .disabled(workspace.covered)
    }
}

private struct CloseMenu: View {
    let workspace: Workspace?
    var body: some View {
        let pane = workspace?.active
        // With one tab left there is nothing to keep the window open for.
        Button(pane.map { $0.tabs.count > 1 } == true ? "Close Tab" : "Close Window") {
            if let workspace, let pane, pane.tabs.count > 1, !workspace.covered, NSApp.keyWindow === workspace.window { pane.close(pane.activeID); workspace.focusFiles() }
            else { NSApp.keyWindow?.performClose(nil) }
        }.keyboardShortcut("w")
        if let pane, pane.tabs.count > 1 {
            Button("Close Other Tabs") { pane.closeOthers(pane.activeID) }.keyboardShortcut("w", modifiers: [.command, .option])
            Button("Close Window") { workspace?.window?.performClose(nil) }.keyboardShortcut("w", modifiers: [.command, .shift])
        }
        Button("Reopen Closed Tab") { pane?.reopenClosed(); workspace?.focusFiles() }.keyboardShortcut("t", modifiers: [.command, .shift]).disabled(pane?.canReopen != true)
    }
}

private struct UndoMenu: View {
    let workspace: Workspace?
    var body: some View {
        Button(workspace?.undoable.map { "Undo \($0.action)" } ?? "Undo") { if typing { edit(Selector(("undo:"))) } else if workspace?.covered == false { workspace?.undo() } }.keyboardShortcut("z")
        Button(workspace?.redoable.map { "Redo \($0.action)" } ?? "Redo") { if typing { edit(Selector(("redo:"))) } else if workspace?.covered == false { workspace?.redo() } }.keyboardShortcut("z", modifiers: [.command, .shift])
    }
}

private struct EditMenu: View {
    let workspace: Workspace?
    /// Files when the keyboard is on them, text when it isn't.
    private func route(_ action: Selector, _ files: (Workspace) -> Void) {
        if let workspace, NSApp.keyWindow === workspace.window, !typing, !workspace.covered {
            files(workspace)
        } else if action == #selector(NSText.copy(_:)), QuickLook.shared.isKeyWindow {
            if !QuickLook.shared.copySelectedText(), let workspace, !workspace.covered { files(workspace) }
        } else {
            edit(action)
        }
    }
    var body: some View {
        Button("Cut") { route(#selector(NSText.cut(_:))) { $0.cutFiles() } }.keyboardShortcut("x")
        Button("Copy") { route(#selector(NSText.copy(_:))) { $0.copyFiles() } }.keyboardShortcut("c")
        Button("Paste") { route(#selector(NSText.paste(_:))) { $0.pasteFilesSmart() } }.keyboardShortcut("v")
        if let workspace {
            Button("Move Copied Files Here") { if !typing { workspace.pasteFilesSmart(forceMove: true) } }.keyboardShortcut("v", modifiers: [.command, .option]).disabled(workspace.covered)
            Button("Paste with Options…") { if !typing { workspace.pasteFiles() } }.keyboardShortcut("v", modifiers: [.command, .shift]).disabled(workspace.covered)
        }
        Divider()
        Button("Select All") {
            if QuickLook.shared.selectAllText() { return }
            if !edit(#selector(NSResponder.selectAll(_:))), let workspace, NSApp.keyWindow === workspace.window, !workspace.covered {
                workspace.focusFiles()
                DispatchQueue.main.async { edit(#selector(NSResponder.selectAll(_:))) }
            }
        }.keyboardShortcut("a")
        Button("Deselect All") { if !typing { workspace?.deselectAll() } }.keyboardShortcut("a", modifiers: [.command, .option]).disabled(workspace?.active.tab.hasSelection != true)
        if let workspace {
            Divider()
            Button("Copy Path") { workspace.copyPaths(as: .posix) }.keyboardShortcut("c", modifiers: [.command, .option])
            Button("Copy Path for the Terminal") { workspace.copyPaths(as: .shellEscaped) }.keyboardShortcut("c", modifiers: [.command, .option, .shift])
            Menu("Copy Path As") { ForEach(PathCopyFormat.allCases) { style in Button(style.rawValue) { workspace.copyPaths(as: style) } } }
        }
    }
}

private struct ViewMenu: View {
    @Bindable var workspace: Workspace
    var body: some View {
        let options = ViewOptions.shared, tab = workspace.active.tab
        Picker("View As", selection: Binding(get: { tab.viewMode }, set: { tab.viewMode = $0; workspace.focusFiles() })) {
            Text("as Icons").tag(BrowserViewMode.icons).keyboardShortcut("1")
            Text("as List").tag(BrowserViewMode.list).keyboardShortcut("2")
            Text("as Columns").tag(BrowserViewMode.columns).keyboardShortcut("3")
        }.pickerStyle(.inline)
        ArrangementMenu(workspace: workspace, tab: tab)
        Toggle("Show Hidden Files", isOn: Binding(get: { tab.showHidden }, set: { _ in tab.toggleHidden() })).keyboardShortcut(".", modifiers: [.command, .shift])
        Button("View Options…") { workspace.showingViewOptions.toggle() }.keyboardShortcut("j")
        Divider()
        Button("Zoom In") { options.zoomIn() }.keyboardShortcut("+").disabled(options.zoom >= ViewOptions.zoomSteps.last!)
        Button("Zoom Out") { options.zoomOut() }.keyboardShortcut("-").disabled(options.zoom <= ViewOptions.zoomSteps.first!)
        Button("Actual Size") { options.zoom = 1 }.keyboardShortcut("0").disabled(options.zoom == 1)
        Divider()
        Toggle("Two Panes", isOn: $workspace.dual).keyboardShortcut("d", modifiers: [.command, .shift])
        Toggle("Stack Panes", isOn: $workspace.stackedPanes)
        Toggle("Inspector", isOn: $workspace.inspector).keyboardShortcut("i", modifiers: [.command, .option])
        Toggle("Terminal", isOn: $workspace.shellVisible).keyboardShortcut("j", modifiers: [.command, .option])
        Toggle("Bookmark Bar", isOn: $workspace.bookmarksVisible).disabled(workspace.bookmarks.items.isEmpty)
        Toggle("Collection Shelf", isOn: $workspace.shelfVisible)
        DockMenu(layout: $workspace.layout)
        Button("Refresh") { workspace.refresh() }.keyboardShortcut("r")
    }
}

private struct ToolbarDisplayMenu: View {
    let workspace: Workspace?
    var body: some View {
        Menu("Toolbar Buttons") {
            Button("Icons and Text") { show(.iconAndLabel) }
            Button("Icons Only") { show(.iconOnly) }
            Button("Text Only") { show(.labelOnly) }
            if let workspace {
                Divider()
                Button("Customize Button Colors…") { workspace.present(.toolbarColors) }
            }
        }
    }
    private func show(_ mode: NSToolbar.DisplayMode) {
        guard let toolbar = NSApp.keyWindow?.toolbar else { return }
        toolbar.autosavesConfiguration = true
        toolbar.displayMode = mode
    }
}

private struct GoMenu: View {
    let workspace: Workspace
    var body: some View {
        let pane = workspace.active, tab = pane.tab
        Button("Jump To…") {
            if QuickLook.shared.performMarkdownLink() { return }
            workspace.showingPalette.toggle()
        }.keyboardShortcut("k")
        Button("Go to Folder…") { workspace.fieldRequest = .path }.keyboardShortcut("g", modifiers: [.command, .shift])
        Button("Connect to Server…") { workspace.present(.connect(ServerRequest())) }.keyboardShortcut("k", modifiers: [.command, .shift]).disabled(workspace.covered)
        Button("Filter This Folder") { workspace.fieldRequest = .filter }.keyboardShortcut("f", modifiers: [.command, .option])
        Button("Find Files…") {
            if QuickLook.shared.performFind() { return }
            workspace.present(.search)
        }.keyboardShortcut("f")
        Divider()
        Button("Back") { tab.back() }.keyboardShortcut("[").disabled(tab.history.isEmpty)
        Button("Forward") { tab.forward() }.keyboardShortcut("]").disabled(tab.future.isEmpty)
        Button("Enclosing Folder") { if typing { edit(#selector(NSResponder.moveToBeginningOfDocument(_:))) } else { tab.goUp() } }.keyboardShortcut(.upArrow).disabled(!tab.canGoUp)
        Divider()
        Group {
            place("Home", "").keyboardShortcut("h", modifiers: [.command, .shift])
            place("Desktop", "Desktop")
            place("Documents", "Documents")
            place("Downloads", "Downloads").keyboardShortcut("l", modifiers: [.command, .option])
            place("iCloud Drive", "Library/Mobile Documents/com~apple~CloudDocs").keyboardShortcut("i", modifiers: [.command, .shift])
            place("Applications", "/Applications").keyboardShortcut("a", modifiers: [.command, .shift])
            place("Utilities", "/Applications/Utilities").keyboardShortcut("u", modifiers: [.command, .shift])
            place("Computer", "/Volumes").keyboardShortcut("c", modifiers: [.command, .shift])
        }
        Group {
            Menu("Recent Folders") { ForEach(workspace.recentFolders, id: \.path) { folder in Button(folder.displayName) { workspace.visit(folder) } } }.disabled(workspace.recentFolders.isEmpty)
        }
        Divider()
        Button("Next Tab") { pane.cycle(by: 1); workspace.focusFiles() }.keyboardShortcut(.tab, modifiers: .control).disabled(pane.tabs.count < 2)
        Button("Previous Tab") { pane.cycle(by: -1); workspace.focusFiles() }.keyboardShortcut(.tab, modifiers: [.control, .shift]).disabled(pane.tabs.count < 2)
        Button("Other Pane") { workspace.switchPane() }.keyboardShortcut("`", modifiers: .control).disabled(!workspace.dual)
    }
    private func place(_ title: String, _ name: String) -> some View {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return Button(title) { workspace.visit(name.isEmpty ? home : name.hasPrefix("/") ? URL(fileURLWithPath: name) : home.appendingPathComponent(name)) }
    }
}
