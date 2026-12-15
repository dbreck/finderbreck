import SwiftUI
import AppKit
import Darwin
import SwiftTerm
import FinderBreckCore

enum DockEdge: String, Codable, CaseIterable {
    case left = "Left", right = "Right", top = "Top", bottom = "Bottom"
    var side: Bool { self == .left || self == .right }
}

enum BrowserModule: String, Codable, CaseIterable {
    case inspector = "Inspector", shelf = "Collection Shelf", terminal = "Terminal"
}

struct ModuleLayout: Codable, Equatable {
    var order = BrowserModule.allCases
    var inspector = DockEdge.right
    var shelf = DockEdge.bottom
    var terminal = DockEdge.bottom

    func modules(at edge: DockEdge) -> [BrowserModule] {
        order.filter { module in
            switch module {
            case .inspector: return inspector == edge
            case .shelf: return shelf == edge
            case .terminal: return terminal == edge
            }
        }
    }
    mutating func moveFirst(_ module: BrowserModule) {
        order.removeAll { $0 == module }
        order.insert(module, at: 0)
    }
}

struct DockMenu: View {
    @Binding var layout: ModuleLayout
    var body: some View {
        Menu("Arrange Modules") {
            Picker("Inspector", selection: $layout.inspector) { edges }
            Picker("Collection Shelf", selection: $layout.shelf) { edges }
            Picker("Terminal", selection: $layout.terminal) { edges }
            Menu("Move First") {
                ForEach(layout.order, id: \.self) { module in
                    Button(module.rawValue) { layout.moveFirst(module) }
                }
            }
            Button("Reset Positions") { layout = ModuleLayout() }
        }
    }
    private var edges: some View { ForEach(DockEdge.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
}

// A view can move between docks without destroying its PTY.
// Only sends `cd` when explicitly requested or when tcgetpgrp confirms the login shell
// itself is in the foreground (never into vim, Claude, or another running foreground command).
@MainActor @Observable final class ShellSession: NSObject, LocalProcessTerminalViewDelegate {
    private static let activeSessions = NSHashTable<ShellSession>.weakObjects()
    static func stopAll() {
        for session in activeSessions.allObjects { session.stop() }
    }
    override init() {
        super.init()
        Self.activeSessions.add(self)
    }

    private(set) var terminal: LocalProcessTerminalView?
    private(set) var folder: URL?
    private(set) var message: String?
    var active: Bool { terminal != nil && message == nil }

    var isShellIdleAtPrompt: Bool {
        guard active, let terminal else { return false }
        let fd = terminal.process.childfd
        let shellPid = terminal.process.shellPid
        guard fd >= 0, shellPid > 0 else { return false }
        let fgPgrp = tcgetpgrp(fd)
        let shellPgrp = getpgid(shellPid)
        return fgPgrp > 0 && shellPgrp > 0 && fgPgrp == shellPgrp
    }

    func ensureStarted(at url: URL) {
        if !active {
            start(at: url)
        }
    }

    func start(at url: URL) {
        stop()
        guard url.isFileURL, (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            message = "Folder unavailable"; return
        }
        let view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 760, height: 210))
        view.processDelegate = self
        view.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        terminal = view
        folder = url.standardizedFileURL
        view.startProcess(executable: "/bin/zsh", args: ["-l"], currentDirectory: url.path)
    }

    func cdIfIdle(to url: URL) {
        let target = url.standardizedFileURL
        guard target != folder, isShellIdleAtPrompt, let terminal else { return }
        let escaped = PathFormatter.shellEscape(target.path)
        terminal.send(txt: "cd \(escaped)\n")
        folder = target
    }

    func cdExplicit(to url: URL) {
        let target = url.standardizedFileURL
        guard active, let terminal else { start(at: target); return }
        let escaped = PathFormatter.shellEscape(target.path)
        terminal.send(txt: "cd \(escaped)\n")
        folder = target
    }

    func stop() {
        terminal?.processDelegate = nil
        if active { terminal?.terminate() }
        terminal = nil; folder = nil; message = nil
    }

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard let directory, let parsed = URL(string: directory), parsed.isFileURL else { return }
        folder = parsed.standardizedFileURL
    }
    func processTerminated(source: TerminalView, exitCode: Int32?) {
        if source === terminal { message = "Session ended" }
    }
    func processFailedToStart(source: TerminalView, error: LocalProcessError) {
        if source === terminal { message = "Unable to start shell" }
    }
}

enum DevAppLauncher {
    struct AppTarget: Identifiable {
        let id: String
        let name: String
        let bundleIDs: [String]
        let symbol: String
        var appURL: URL? {
            for bid in bundleIDs {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) { return url }
            }
            return nil
        }
    }

    static let editors: [AppTarget] = [
        AppTarget(id: "cursor", name: "Cursor", bundleIDs: ["com.todesktop.230313mzl4w4u92"], symbol: "cursorarrow.rays"),
        AppTarget(id: "vscode", name: "VS Code", bundleIDs: ["com.microsoft.VSCode"], symbol: "chevron.left.forwardslash.chevron.right"),
        AppTarget(id: "zed", name: "Zed", bundleIDs: ["dev.zed.Zed"], symbol: "bolt.horizontal"),
        AppTarget(id: "xcode", name: "Xcode", bundleIDs: ["com.apple.dt.Xcode"], symbol: "hammer")
    ]

    static let terminals: [AppTarget] = [
        AppTarget(id: "ghostty", name: "Ghostty", bundleIDs: ["com.mitchellh.ghostty"], symbol: "terminal"),
        AppTarget(id: "iterm", name: "iTerm", bundleIDs: ["com.googlecode.iterm2"], symbol: "terminal"),
        AppTarget(id: "warp", name: "Warp", bundleIDs: ["dev.warp.Warp-Stable"], symbol: "terminal"),
        AppTarget(id: "terminal", name: "Terminal", bundleIDs: ["com.apple.Terminal"], symbol: "apple.terminal")
    ]

    static func installedEditors() -> [AppTarget] { editors.filter { $0.appURL != nil } }
    static func installedTerminals() -> [AppTarget] { terminals.filter { $0.appURL != nil } }

    static func open(_ folder: URL, in target: AppTarget) {
        guard let app = target.appURL else { return }
        NSWorkspace.shared.open([folder], withApplicationAt: app, configuration: .init(), completionHandler: nil)
    }
}

private struct TerminalHost: NSViewRepresentable {
    let terminal: LocalProcessTerminalView
    func makeNSView(context: Context) -> LocalProcessTerminalView {
        DispatchQueue.main.async { terminal.window?.makeFirstResponder(terminal) }
        return terminal
    }
    func updateNSView(_ view: LocalProcessTerminalView, context: Context) {}
}

struct ShellPanel: View {
    let session: ShellSession
    let directory: URL
    @Binding var visible: Bool
    @Bindable private var theme = AppTheme.shared
    @State private var confirm = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "terminal.fill")
                    .foregroundStyle(theme.accentColor)
                Text(session.message ?? PathFormatter.format(session.folder ?? directory, as: .tilde))
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(session.folder?.path ?? directory.path)
                Spacer()

                Toggle("Follow folder", isOn: $theme.terminalFollowsFolder)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
                    .help("Automatically cd when navigating folders while shell is idle")

                if session.active && session.folder?.standardizedFileURL != directory.standardizedFileURL {
                    Button("cd Here") {
                        session.cdExplicit(to: directory)
                    }
                    .controlSize(.small)
                    .help("Send cd to \(directory.path)")
                }

                Menu {
                    let editors = DevAppLauncher.installedEditors()
                    if !editors.isEmpty {
                        Section("Open Folder in Editor") {
                            ForEach(editors) { ed in
                                Button(ed.name) { DevAppLauncher.open(directory, in: ed) }
                            }
                        }
                    }
                    let terms = DevAppLauncher.installedTerminals()
                    if !terms.isEmpty {
                        Section("Open in External Terminal") {
                            ForEach(terms) { term in
                                Button(term.name) { DevAppLauncher.open(directory, in: term) }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.forward.app")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Open folder in external editor or terminal")

                Button(session.active ? "Restart Here" : "Start Here") {
                    if session.active { confirm = true } else { session.start(at: directory) }
                }
                .controlSize(.small)
                .help(directory.path)

                Button { visible = false } label: {
                    Image(systemName: "chevron.down")
                }
                .buttonStyle(.plain)
                .help("Hide Terminal and keep the shell running (⌥⌘J)")
            }
            .font(.caption)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.bar)

            Divider().opacity(0.4)

            if let terminal = session.terminal {
                TerminalHost(terminal: terminal)
                    .id(ObjectIdentifier(terminal))
                    .frame(minHeight: 130)
            } else {
                ProgressView("Starting zsh in \(directory.lastPathComponent)…")
                    .font(.caption)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(.background)
        .onAppear {
            session.ensureStarted(at: directory)
        }
        .onChange(of: directory) {
            if theme.terminalFollowsFolder {
                session.cdIfIdle(to: directory)
            }
        }
        .confirmationDialog("End this shell and start a new one in \(directory.path)?", isPresented: $confirm) {
            Button("Restart Here", role: .destructive) { session.start(at: directory) }
        }
    }
}

struct WindowFrameRestorer: NSViewRepresentable {
    let id: UUID
    final class Anchor: NSView {
        var key = ""
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, !key.isEmpty, window.frameAutosaveName != key else { return }
            window.setFrameUsingName(key)
            window.setFrameAutosaveName(key)
        }
    }
    func makeNSView(context: Context) -> Anchor {
        let view = Anchor()
        view.key = "FinderBreck.browser." + id.uuidString
        return view
    }
    func updateNSView(_ view: Anchor, context: Context) {}
}
