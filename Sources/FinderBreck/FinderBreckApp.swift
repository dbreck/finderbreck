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

extension Notification.Name {
    static let finderBreckOpenFind = Notification.Name("FinderBreck.OpenFind")
    static let finderBreckOpenPalette = Notification.Name("FinderBreck.OpenPalette")
    static let finderBreckOpenTrash = Notification.Name("FinderBreck.OpenTrash")
    static let finderBreckPinCurrent = Notification.Name("FinderBreck.PinCurrent")
    static let finderBreckOpenExternalURLs = Notification.Name("FinderBreck.OpenExternalURLs")
}

@MainActor
final class ExternalOpenQueue {
    static let shared = ExternalOpenQueue()
    private var pending: [URL] = []

    func enqueue(_ urls: [URL]) {
        let fileURLs = urls.filter(\.isFileURL)
        guard !fileURLs.isEmpty else { return }
        pending.append(contentsOf: fileURLs)
        NotificationCenter.default.post(name: .finderBreckOpenExternalURLs, object: nil)
    }

    func drain() -> [URL] {
        let items = pending
        pending.removeAll()
        return items
    }
}

@main struct FinderBreckApp: App {
    @State private var transfers = TransferQueue(journalURL: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/FinderBreck/transfer-queue.json"))
    @Bindable private var theme = AppTheme.shared
    @FocusedValue(\.browserWorkspace) private var workspace
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("FinderBreck", id: "browser", for: UUID.self) { $windowID in
            WorkspaceHost(transfers: transfers, sessions: .shared, windowID: $windowID)
                .frame(minWidth: 1000, minHeight: 640)
                .tint(theme.accentColor)
                .preferredColorScheme(theme.appearance.colorScheme)
                .onAppear { delegate.transfers = transfers; delegate.sessions = .shared }
        }
        .defaultSize(width: 1440, height: 880)
        .commands { ToolbarCommands(); BrowserCommands(workspace: workspace) }

        Settings {
            SettingsView()
                .tint(theme.accentColor)
                .preferredColorScheme(theme.appearance.colorScheme)
        }
    }
}

private struct WorkspaceHost: View {
    let transfers: TransferQueue
    let sessions: WindowSessions
    @Binding var windowID: UUID?
    @Environment(\.openWindow) private var openWindow
    @State private var workspace: Workspace?

    var body: some View {
        Group {
            if let workspace {
                BrowserWindow(workspace: workspace)
                    .background { if let windowID { WindowFrameRestorer(id: windowID) } }
                    .focusedSceneValue(\.browserWorkspace, workspace)
                    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in workspace.refresh() }
                    .onReceive(NotificationCenter.default.publisher(for: .finderBreckOpenExternalURLs)) { _ in
                        guard NSApp.keyWindow != nil || sessions.snapshot(for: windowID ?? UUID()) != nil || true else { return }
                        let urls = ExternalOpenQueue.shared.drain()
                        if !urls.isEmpty { workspace.revealExternalURLs(urls) }
                    }
            } else { ProgressView("Opening workspace…") }
        }
        .task {
            // View initializers run repeatedly. Construct this resource-owning model
            // only after SwiftUI has installed the window's persistent State storage.
            if workspace == nil {
                let id = sessions.claim(windowID)
                windowID = id
                let model = Workspace(transfers: transfers, restoring: sessions.snapshot(for: id))
                workspace = model
                sessions.record(id, workspace: model.snapshot)
                let initialExternal = ExternalOpenQueue.shared.drain()
                if !initialExternal.isEmpty { model.revealExternalURLs(initialExternal) }
                for other in sessions.additionalWindows(excluding: id) { openWindow(id: "browser", value: other) }
            }
        }
        .onChange(of: workspace?.snapshot) {
            if let id = windowID, let snapshot = workspace?.snapshot { sessions.record(id, workspace: snapshot) }
        }
        .onDisappear { workspace?.shell.stop(); if let id = windowID { sessions.close(id) } }
    }
}

private struct BrowserCommands: Commands {
    let workspace: Workspace?
    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") {
                UpdateChecker.shared.checkManually()
            }
        }
        CommandGroup(replacing: .undoRedo) {
            Button("Undo") {
                if isTextOrTerminalFocused() {
                    NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
                } else if let workspace,
                          let job = workspace.transfers.jobs.last(where: { $0.finished && !$0.undoOperations.isEmpty && !$0.undoSubmitted && !$0.label.hasPrefix("Undo: ") }) {
                    workspace.transfers.undoMoves(job)
                }
            }
            .keyboardShortcut("z", modifiers: .command)

            Button("Redo") {
                if isTextOrTerminalFocused() {
                    NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
                } else if let workspace,
                          let job = workspace.transfers.jobs.last(where: { $0.finished && !$0.undoOperations.isEmpty && !$0.undoSubmitted && $0.label.hasPrefix("Undo: ") }) {
                    workspace.transfers.undoMoves(job)
                }
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .pasteboard) {
            Button("Cut") {
                if isTextOrTerminalFocused() {
                    NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil)
                } else {
                    workspace?.cutFiles()
                }
            }
            .keyboardShortcut("x", modifiers: .command)

            Button("Copy") {
                if isTextOrTerminalFocused() {
                    NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
                } else {
                    workspace?.copyFiles()
                }
            }
            .keyboardShortcut("c", modifiers: .command)

            Button("Paste") {
                if isTextOrTerminalFocused() {
                    NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
                } else {
                    workspace?.pasteFilesSmart(forceMove: false)
                }
            }
            .keyboardShortcut("v", modifiers: .command)

            Button("Move Items Here") {
                if !isTextOrTerminalFocused() {
                    workspace?.pasteFilesSmart(forceMove: true)
                }
            }
            .keyboardShortcut("v", modifiers: [.command, .option])

            Divider()

            Button("Select All") {
                if isTextOrTerminalFocused() {
                    NSApp.sendAction(#selector(NSResponder.selectAll(_:)), to: nil, from: nil)
                } else if let workspace {
                    let all = workspace.active.tab.visible.map(\.url)
                    workspace.active.tab.selection = Set(all)
                }
            }
            .keyboardShortcut("a", modifiers: .command)
        }
        CommandGroup(after: .newItem) {
            if let workspace {
                Button("New Tab") { workspace.active.add() }.keyboardShortcut("t")
                Button("Close Tab") { workspace.active.close(workspace.active.activeID) }.keyboardShortcut("w", modifiers: [.command, .shift])
                Button("Open Folder…") { workspace.chooseFolder() }.keyboardShortcut("o", modifiers: [.command, .shift])
                Divider()
                Menu("New File from Template") {
                    Button("Empty File (Untitled.txt)") { workspace.createFileFromTemplate(name: "Untitled.txt", contents: "") }
                    Button("HTML Page (index.html)") {
                        workspace.createFileFromTemplate(name: "index.html", contents: "<!doctype html>\n<html lang=\"en\">\n<head>\n  <meta charset=\"utf-8\" />\n  <meta name=\"viewport\" content=\"width=device-width, initial-scale=1\" />\n  <title>Untitled</title>\n</head>\n<body>\n</body>\n</html>\n")
                    }
                    Button("Stylesheet (style.css)") { workspace.createFileFromTemplate(name: "style.css", contents: "/* Styles */\n") }
                    Button("Markdown Note (NOTES.md)") { workspace.createFileFromTemplate(name: "NOTES.md", contents: "# Notes\n\n") }
                    Button("React Component (Component.tsx)") {
                        workspace.createFileFromTemplate(name: "Component.tsx", contents: "export function Component() {\n  return <div />;\n}\n")
                    }
                }
            }
        }
        CommandGroup(before: .toolbar) {
            if let workspace {
                Picker("View As", selection: Binding(get: { workspace.active.tab.viewMode }, set: { workspace.active.tab.viewMode = $0 })) {
                    Text("Icons").tag(BrowserViewMode.icons).keyboardShortcut("1")
                    Text("List").tag(BrowserViewMode.list).keyboardShortcut("2")
                    Text("Columns").tag(BrowserViewMode.columns).keyboardShortcut("3")
                }
                Divider()
            }
        }
        CommandGroup(after: .toolbar) {
            Menu("Toolbar Display") {
                Button("Icons and Text") { setToolbarDisplay(.iconAndLabel) }
                Button("Icons Only") { setToolbarDisplay(.iconOnly) }
                Button("Text Only") { setToolbarDisplay(.labelOnly) }
            }
        }
        CommandMenu("Browse") {
            if let workspace {
                Button("Command Palette…") { NotificationCenter.default.post(name: .finderBreckOpenPalette, object: nil) }
                    .keyboardShortcut("k", modifiers: .command)
                Button("Find Files…") { NotificationCenter.default.post(name: .finderBreckOpenFind, object: nil) }
                    .keyboardShortcut("f", modifiers: .command)
                Button("Filter Current Folder") { NotificationCenter.default.post(name: .finderBreckFocusFilter, object: nil) }
                    .keyboardShortcut("f", modifiers: [.command, .option])
                Button("Go to Folder Path…") { NotificationCenter.default.post(name: .finderBreckFocusPath, object: nil) }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                Divider()
                Button("Back") { workspace.active.tab.back() }.keyboardShortcut("[")
                Button("Forward") { workspace.active.tab.forward() }.keyboardShortcut("]")
                Button("Enclosing Folder") { workspace.active.tab.navigate(workspace.active.tab.url.deletingLastPathComponent()) }.keyboardShortcut(.upArrow, modifiers: .command)
                Button("Refresh") { workspace.refresh() }.keyboardShortcut("r")
                Divider()
                Toggle("Dual Pane", isOn: Binding(get: { workspace.dual }, set: { workspace.dual = $0 })).keyboardShortcut("d", modifiers: [.command, .shift])
                Toggle("Stack Panes Vertically", isOn: Binding(get: { workspace.stackedPanes }, set: { workspace.stackedPanes = $0 }))
                Toggle("Inspector", isOn: Binding(get: { workspace.inspector }, set: { workspace.inspector = $0 })).keyboardShortcut("i", modifiers: [.command, .option])
                Toggle("Embedded Terminal", isOn: Binding(get: { workspace.shellVisible }, set: { workspace.shellVisible = $0 })).keyboardShortcut("j", modifiers: [.command, .option])
                Toggle("Bookmark Bar", isOn: Binding(get: { workspace.bookmarksVisible }, set: { workspace.bookmarksVisible = $0 }))
                Toggle("Collection Shelf", isOn: Binding(get: { workspace.shelfVisible }, set: { workspace.shelfVisible = $0 }))
                Button("Show / Hide Hidden Files") { workspace.active.tab.showHidden.toggle(); workspace.active.tab.reload() }.keyboardShortcut(".", modifiers: [.command, .shift])
                Divider()
                Button("Copy POSIX Path") { workspace.copyPaths(as: .posix) }.keyboardShortcut("c", modifiers: [.command, .option])
                Button("Copy Shell-Escaped Path") { workspace.copyPaths(as: .shellEscaped) }.keyboardShortcut("c", modifiers: [.command, .option, .shift])
                Menu("Copy Path As") {
                    ForEach(PathCopyFormat.allCases) { style in
                        Button(style.rawValue) { workspace.copyPaths(as: style) }
                    }
                }
                Button("Paste Files…") { workspace.pasteFiles() }.keyboardShortcut("v", modifiers: [.command, .shift])
                Button("Pin Current Folder to Favorites…") { NotificationCenter.default.post(name: .finderBreckPinCurrent, object: nil) }
                Divider()
                Button("Move to Trash…") { workspace.trashSelection() }.keyboardShortcut(.delete, modifiers: .command)
                Button("Delete Immediately…") { workspace.deleteSelectionPermanently() }.keyboardShortcut(.delete, modifiers: [.command, .option])
                Button("Manage / Empty Trash…") { NotificationCenter.default.post(name: .finderBreckOpenTrash, object: nil) }
                Divider()
                Button("Open External Terminal Here") { workspace.terminal() }
                Button("Save Workspace") { workspace.saveWorkspace() }
                Button("Restore Workspace") { workspace.restoreWorkspace() }
            }
        }
    }

    private func isTextOrTerminalFocused() -> Bool {
        guard let responder = NSApp.keyWindow?.firstResponder else { return false }
        if responder is NSText || responder is NSTextView { return true }
        let className = NSStringFromClass(type(of: responder))
        if className.contains("Terminal") || className.contains("FieldEditor") { return true }
        return false
    }

    private func setToolbarDisplay(_ mode: NSToolbar.DisplayMode) {
        guard let toolbar = NSApp.keyWindow?.toolbar else { return }
        toolbar.autosavesConfiguration = true
        toolbar.displayMode = mode
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var transfers: TransferQueue?
    weak var sessions: WindowSessions?
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if !UnsavedFileEditors.ids.isEmpty {
            let alert = NSAlert()
            alert.messageText = "File edits are unsaved"
            alert.informativeText = "Save or discard the open file edits before quitting FinderBreck."
            alert.addButton(withTitle: "Keep Editing"); alert.runModal()
            return .terminateCancel
        }
        guard transfers?.hasPending == true else { sessions?.terminating = true; return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "File operations are pending"
        alert.informativeText = "Finish or cancel the queue before quitting. Copies stop at the next callback; moves and other actions finish their current item."
        alert.runModal()
        return .terminateCancel
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleRevealAppleEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kAEMiscStandards),
            andEventID: AEEventID(kAEActivate)
        )
        UpdateChecker.shared.checkOnLaunch()
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            ExternalOpenQueue.shared.enqueue(urls)
        }
    }
    @objc private func handleRevealAppleEvent(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        guard let direct = event.paramDescriptor(forKeyword: keyDirectObject) else { return }
        var urls: [URL] = []
        if direct.descriptorType == typeAEList {
            for i in 1...max(1, direct.numberOfItems) {
                if let item = direct.atIndex(i)?.fileURLValue { urls.append(item) }
            }
        } else if let single = direct.fileURLValue {
            urls.append(single)
        }
        if !urls.isEmpty {
            Task { @MainActor in
                ExternalOpenQueue.shared.enqueue(urls)
            }
        }
    }
    func applicationWillTerminate(_ notification: Notification) { ShellSession.stopAll() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { transfers?.hasPending != true }
}
