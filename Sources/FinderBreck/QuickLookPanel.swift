import SwiftUI
import AppKit
import Quartz
import Observation
import FinderBreckCore

/// What the floating preview shows. It follows the selection, so moving through files keeps working while it is open.
@Observable @MainActor final class QuickLookContent {
    fileprivate(set) var workspace: Workspace?
    /// Files from somewhere other than a pane, such as search results.
    fileprivate(set) var fixed: [URL] = []
    fileprivate(set) var index = 0
    /// Stays up while nothing is selected.
    fileprivate var last: URL?
    var files: [URL] { workspace?.active.tab.selected.map(\.url) ?? fixed }
    var position: Int { min(index, max(0, files.count - 1)) }
    var url: URL? { let files = files; return files.isEmpty ? last : files[min(index, files.count - 1)] }
    /// Changes when the folder does, so an edited file is drawn again.
    var revision: Int { workspace?.active.tab.reloadRevision ?? 0 }
    func step(_ direction: Int) { index = min(max(0, files.count - 1), max(0, position + direction)) }
}

@MainActor final class QuickLook: NSObject, NSWindowDelegate {
    static let shared = QuickLook()
    let content = QuickLookContent()
    private var panel: QuickLookPanel?
    var isVisible: Bool { panel?.isVisible == true }

    func toggle(_ workspace: Workspace) {
        if isVisible { close(); return }
        guard workspace.active.tab.hasSelection else { return }
        content.workspace = workspace; content.fixed = []; content.index = 0
        present()
        // The arrow keys are handed to the files, so the files need the keyboard.
        workspace.focusFiles()
    }
    func show(_ files: [URL], at index: Int = 0) {
        content.workspace = nil; content.fixed = files; content.index = index
        present()
    }
    func close() { panel?.orderOut(nil); forget() }
    func windowWillClose(_ notification: Notification) { forget() }
    private func forget() { content.workspace = nil; content.fixed = []; content.last = nil }

    private func present() {
        let panel = panel ?? makePanel()
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
    }
    private func makePanel() -> QuickLookPanel {
        let panel = QuickLookPanel(contentRect: NSRect(x: 0, y: 0, width: 860, height: 640), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        panel.minSize = NSSize(width: 440, height: 320)
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        // Opened and closed with the Space bar many times a day, so it simply appears.
        panel.animationBehavior = .none
        panel.delegate = self
        panel.used = { [weak self] in self?.use($0) ?? false }
        panel.contentViewController = NSHostingController(rootView: QuickLookView(content: content, titled: { [weak panel] in panel?.title = $0 }, close: { [weak self] in self?.close() }))
        if !panel.setFrameUsingName("FinderBreckQuickLookWindow") { panel.setContentSize(NSSize(width: 860, height: 640)); panel.center() }
        panel.setFrameAutosaveName("FinderBreckQuickLookWindow")
        return panel
    }

    /// True when the key was used.
    func use(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch event.keyCode {
        case 49 where flags.isEmpty, 53 where flags.isEmpty: close()
        case 123...126 where flags.isEmpty:
            let forward = event.keyCode == 124 || event.keyCode == 125
            if content.files.count > 1 { content.step(forward ? 1 : -1) } else { return Self.forward(event) }
        case 51 where flags == .command: return Self.forward(event)
        default: return false
        }
        return true
    }
    /// The browser window stays the main window while this panel has the keyboard.
    private static func forward(_ event: NSEvent) -> Bool {
        guard let files = NSApp.mainWindow?.firstResponder as? NSView, files is FileTable || files is FileGridView else { return false }
        files.keyDown(with: event)
        return true
    }
}

private final class QuickLookPanel: NSPanel {
    var used: ((NSEvent) -> Bool)?
    /// Before anything inside the preview sees the key: a PDF would otherwise keep the arrows for itself.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, !(firstResponder is NSText), used?(event) == true { return }
        super.sendEvent(event)
    }
    override func cancelOperation(_ sender: Any?) { close() }
}

private struct QuickLookView: View {
    let content: QuickLookContent
    let titled: (String) -> Void
    let close: () -> Void
    @State private var facts = ""

    var body: some View {
        let url = content.url, files = content.files
        VStack(spacing: 0) {
            Group {
                if let url { QuickPreview(url: url, revision: content.revision) } else { Color.clear }
            }
            .frame(minWidth: 420, maxWidth: .infinity, minHeight: 280, maxHeight: .infinity)
            .background(Color.black.opacity(0.08))

            Divider()

            HStack(spacing: zoomed(10)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(url?.lastPathComponent ?? "").font(.ui(12.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text(facts).font(.ui(11)).foregroundStyle(.secondary).lineLimit(1)
                }
                .help(url?.path ?? "")
                Spacer()
                if files.count > 1 {
                    HStack(spacing: 2) {
                        Button { content.step(-1) } label: { Image(systemName: "chevron.left").frame(width: zoomed(24), height: zoomed(22)) }
                            .disabled(content.position == 0).help("Previous (←)")
                        Text("\(content.position + 1) of \(files.count)").font(.ui(11)).monospacedDigit().foregroundStyle(.secondary)
                        Button { content.step(1) } label: { Image(systemName: "chevron.right").frame(width: zoomed(24), height: zoomed(22)) }
                            .disabled(content.position == files.count - 1).help("Next (→)")
                    }
                    .buttonStyle(.borderless)
                }
                Button("Open") { if let url { NSWorkspace.shared.open(url); close() } }.disabled(url == nil)
            }
            .padding(.horizontal, zoomed(14))
            .padding(.vertical, zoomed(9))
            .background(.bar)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: files) { content.index = 0 }
        .onChange(of: url, initial: true) {
            if let url { content.last = url; titled(url.lastPathComponent) }
        }
        .task(id: "\(url?.path ?? "")|\(content.revision)") {
            guard let url else { facts = ""; return }
            let found = await Task.detached(priority: .userInitiated) { await Self.describe(url) }.value
            guard !Task.isCancelled else { return }
            if let found { facts = found } else { close() }
        }
    }
    /// Nil when the file has gone.
    nonisolated private static func describe(_ url: URL) async -> String? {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .localizedTypeDescriptionKey]) else { return nil }
        let pixels = await FileFacts.pixelSize(of: url).map { "\(Int($0.width.rounded())) × \(Int($0.height.rounded()))" }
        let size = values.isDirectory == true ? nil : values.fileSize.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
        let modified = values.contentModificationDate.map { "Modified \($0.formatted(date: .abbreviated, time: .shortened))" }
        return [values.localizedTypeDescription, pixels, size, modified].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Lives only in the Quick Look panel: inside the browser window its remote view swallows clicks meant for its neighbors.
private struct QuickPreview: NSViewRepresentable {
    let url: URL
    let revision: Int
    final class Coordinator { var revision: Int? }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.autostarts = true; view.shouldCloseWithWindow = false
        return view
    }
    func updateNSView(_ view: QLPreviewView, context: Context) {
        if (view.previewItem as? NSURL) != url as NSURL { view.previewItem = url as NSURL }
        else if context.coordinator.revision != revision { view.refreshPreviewItem() }
        context.coordinator.revision = revision
    }
    static func dismantleNSView(_ view: QLPreviewView, coordinator: Coordinator) { view.previewItem = nil; view.close() }
}
