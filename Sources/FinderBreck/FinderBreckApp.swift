import SwiftUI
import AppKit
import FinderBreckCore

/// Files and folders other apps asked for, held until a window is ready to show them.
@MainActor final class ExternalOpenQueue {
    static let shared = ExternalOpenQueue()
    static let arrived = Notification.Name("FinderBreck.OpenExternalURLs")
    struct Request: Equatable {
        let urls: [URL]
        /// Show the items in their folder instead of opening them.
        let selecting: Bool
    }
    private var pending: [Request] = []

    func enqueue(_ urls: [URL], selecting: Bool = false) {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }
        pending.append(Request(urls: files, selecting: selecting))
        NotificationCenter.default.post(name: Self.arrived, object: nil)
    }
    func drain() -> [Request] { defer { pending = [] }; return pending }
}

@main struct FinderBreckApp: App {
    @State private var transfers = TransferQueue(journalURL: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/FinderBreck/transfer-queue.json"))
    private let theme = AppTheme.shared
    @FocusedValue(\.browserWorkspace) private var workspace
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("FinderBreck", id: "browser", for: UUID.self) { $windowID in
            WorkspaceHost(transfers: transfers, sessions: .shared, windowID: $windowID)
                .frame(minWidth: 720, minHeight: 480)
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
    /// The browser window used last. New windows start as a copy of it, and requests from other apps go to it.
    private static weak var front: Workspace?

    var body: some View {
        Group {
            if let workspace {
                BrowserWindow(workspace: workspace)
                    .background { if let windowID { WindowFrameRestorer(id: windowID) { workspace.window = $0 } } }
                    .focusedSceneValue(\.browserWorkspace, workspace)
                    // Otherwise every folder or file sent by another app also opens a new window.
                    .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeMainNotification)) { if ($0.object as? NSWindow) === workspace.window { Self.front = workspace } }
                    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in AppTheme.shared.forgetCustomIcons(); workspace.recheck() }
                    .onReceive(NotificationCenter.default.publisher(for: ExternalOpenQueue.arrived)) { _ in if Self.front == nil || Self.front === workspace { showRequests(in: workspace) } }
            } else { Color.clear }
        }
        .task {
            // View initializers run repeatedly. Construct this resource-owning model
            // only after SwiftUI has installed the window's persistent State storage.
            if workspace == nil {
                let id = sessions.claim(windowID)
                windowID = id
                let folder = NewWindows.take(id)
                let usual = sessions.snapshot(for: id) ?? Self.front?.snapshot
                let model = Workspace(transfers: transfers, restoring: folder.flatMap { usual?.showing($0) } ?? usual)
                if let folder, model.active.tab.url.path != folder.path { model.active.tab.navigate(folder) }
                model.openInNewWindow = { openWindow(id: "browser", value: NewWindows.hold($0)) }
                workspace = model
                sessions.record(id, workspace: model.snapshot)
                showRequests(in: model)
                for other in sessions.additionalWindows(excluding: id) { openWindow(id: "browser", value: other) }
            }
        }
        .onChange(of: workspace?.snapshot) {
            if let id = windowID, let snapshot = workspace?.snapshot { sessions.record(id, workspace: snapshot) }
        }
        .onDisappear {
            workspace?.shell.stop(); workspace?.saveSession()
            if Self.front === workspace { Self.front = nil }
            if let id = windowID { sessions.close(id) }
        }
    }
    private func showRequests(in workspace: Workspace) {
        for request in ExternalOpenQueue.shared.drain() { workspace.revealExternalURLs(request.urls, selecting: request.selecting) }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var transfers: TransferQueue?
    weak var sessions: WindowSessions?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // The browser has its own tabs.
        NSWindow.allowsAutomaticWindowTabbing = false
        // "Show in Finder" arrives as "reveal" or "select", whichever the other app uses.
        for id in ["mvis", "slct"] {
            NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(reveal(_:withReplyEvent:)), forEventClass: AEEventClass(kAEMiscStandards), andEventID: AEEventID(NSHFSTypeCodeFromFileType("'\(id)'")))
        }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        // A bundle is brought forward by whoever opened it. `swift run` has nobody to do that.
        if Bundle.main.bundleURL.pathExtension != "app" { NSApp.setActivationPolicy(.regular); NSApp.activate(ignoringOtherApps: true) }
        UpdateChecker.shared.checkOnLaunch()
    }
    func applicationDidBecomeActive(_ notification: Notification) { DefaultFileBrowserManager.shared.refreshStatus() }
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
        alert.messageText = "File operations are still running"
        alert.informativeText = "Let them finish, or cancel them in the Transfer Queue, then quit."
        alert.runModal()
        return .terminateCancel
    }
    /// Being asked for again, as "Show in Finder" does, needs a new window only when there is none.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { !hasVisibleWindows }
    func application(_ application: NSApplication, open urls: [URL]) { ExternalOpenQueue.shared.enqueue(urls) }
    @objc private func reveal(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        ExternalOpenQueue.shared.enqueue(Self.files(in: event.paramDescriptor(forKeyword: keyDirectObject)), selecting: true)
    }
    static func files(in direct: NSAppleEventDescriptor?) -> [URL] {
        guard let direct else { return [] }
        guard direct.descriptorType == typeAEList else { return [direct.fileURLValue].compactMap { $0 } }
        return direct.numberOfItems == 0 ? [] : (1...direct.numberOfItems).compactMap { direct.atIndex($0)?.fileURLValue }
    }
    func applicationWillTerminate(_ notification: Notification) { ShellSession.stopAll() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { transfers?.hasPending != true }
}
