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
    weak var activeTextView: QuickLookTextView?
    var isVisible: Bool { panel?.isVisible == true }
    var isKeyWindow: Bool { panel?.isKeyWindow == true }

    func toggle(_ workspace: Workspace) {
        if isVisible { requestClose(); return }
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
    /// Called by QuickLookView to guard unsaved inline edits before closing. Returns true when closing may proceed.
    var onRequestClose: (() -> Bool)?
    /// Called by Escape inside the panel when editing. Returns true if handled.
    var onEscapeWhileEditing: (() -> Bool)?
    /// Called after the panel closes so QuickLookView resets any transient editing state.
    var onDidClose: (() -> Void)?
    /// Keeps the panel's standard macOS dirty dot in sync with unsaved inline edits.
    func setDocumentEdited(_ edited: Bool) { panel?.isDocumentEdited = edited }

    func requestClose() {
        if let onRequestClose, !onRequestClose() { return }
        close()
    }
    func close() {
        panel?.isDocumentEdited = false
        panel?.orderOut(nil)
        forget()
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if let onRequestClose, !onRequestClose() { return false }
        return true
    }
    func windowWillClose(_ notification: Notification) { forget() }
    private func forget() {
        content.workspace = nil; content.fixed = []; content.last = nil
        activeTextView = nil
        panel?.isDocumentEdited = false
        onDidClose?()
    }

    /// Copies selected text in Quick Look (or Find bar). Returns false when nothing is selected in a text preview so the caller can fall back to copying the file.
    func copySelectedText() -> Bool {
        guard isKeyWindow else { return false }
        if (panel?.firstResponder as? NSText)?.isEditable == true {
            return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
        }
        if let textView = activeTextView {
            guard textView.hasSelectedText else { return false }
            textView.copy(nil)
            return true
        }
        return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
    }

    /// Selects all text in the Quick Look text preview (or active Find bar).
    func selectAllText() -> Bool {
        guard isKeyWindow else { return false }
        if (panel?.firstResponder as? NSText)?.isEditable == true {
            return NSApp.sendAction(#selector(NSResponder.selectAll(_:)), to: nil, from: nil)
        }
        if let textView = activeTextView {
            panel?.makeFirstResponder(textView)
            textView.selectAll(nil)
            return true
        }
        return false
    }

    /// Opens the inline Find bar when Quick Look is key and displaying selectable text.
    func performFind() -> Bool {
        guard isKeyWindow, let textView = activeTextView else { return false }
        panel?.makeFirstResponder(textView)
        let item = NSMenuItem()
        item.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
        textView.performFindPanelAction(item)
        return true
    }

    /// Inserts a Markdown link when Quick Look is key and editing in Formatted Markdown mode.
    func performMarkdownLink() -> Bool {
        guard isKeyWindow, let textView = activeTextView, textView.isEditable, textView.isMarkdownFormattedEditing else { return false }
        panel?.makeFirstResponder(textView)
        textView.applyMarkdownAction(.link)
        return true
    }

    /// Applies a Markdown formatting action to the active Quick Look editor and keeps focus in the text view.
    func applyMarkdownAction(_ action: MarkdownFormatAction) {
        guard let textView = activeTextView, textView.isEditable else { return }
        panel?.makeFirstResponder(textView)
        textView.applyMarkdownAction(action)
    }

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
        panel.onCancel = { [weak self] in
            guard let self else { return }
            if self.onEscapeWhileEditing?() == true { return }
            self.requestClose()
        }
        panel.contentViewController = NSHostingController(rootView: QuickLookView(content: content, titled: { [weak panel] in panel?.title = $0 }, close: { [weak self] in self?.close() }))
        if !panel.setFrameUsingName("FinderBreckQuickLookWindow") { panel.setContentSize(NSSize(width: 860, height: 640)); panel.center() }
        panel.setFrameAutosaveName("FinderBreckQuickLookWindow")
        return panel
    }

    /// True when the key was used.
    func use(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch event.keyCode {
        case 49 where flags.isEmpty, 53 where flags.isEmpty: requestClose()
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
    var onCancel: (() -> Void)?
    /// Editable text fields (like the inline editor or Find bar) own Space, Escape and arrows; read-only text previews still dismiss on Space/Escape and step files on arrows.
    private var isEditingText: Bool { (firstResponder as? NSText)?.isEditable == true }
    /// Before anything inside the preview sees the key: a PDF or read-only text view would otherwise keep arrows or Space for itself.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, !isEditingText, used?(event) == true { return }
        super.sendEvent(event)
    }
    override func cancelOperation(_ sender: Any?) {
        if let onCancel { onCancel() } else { close() }
    }
}

private enum QuickLookBody {
    case loading
    case text(QuickLookTextDocument)
    case system(URL)
}

private struct QuickLookView: View {
    let content: QuickLookContent
    let titled: (String) -> Void
    let close: () -> Void
    @State private var facts = ""
    @State private var previewBody: QuickLookBody = .loading
    @State private var copiedFeedback = false
    @AppStorage("QuickLookMarkdownFormatted") private var markdownFormatted = true

    // Inline editor state
    @State private var isEditing = false
    @State private var editSnapshot: TextFileSnapshot?
    @State private var draftText = ""
    @State private var isSaving = false
    @State private var editError: String?
    @State private var localReload = 0
    @State private var pendingCloseAfterDiscard = false
    @State private var showingUnsavedAlert = false

    private var activeURL: URL? { isEditing ? editSnapshot?.url : content.url }
    private var isDirty: Bool { isEditing && editSnapshot != nil && draftText != editSnapshot?.text }

    var body: some View {
        let url = activeURL, files = content.files
        let zoom = ViewOptions.shared.zoom
        VStack(spacing: 0) {
            Group {
                if let url {
                    switch previewBody {
                    case .text(let document) where document.url == url:
                        VStack(spacing: 0) {
                            if isEditing && document.canFormatMarkdown && markdownFormatted {
                                QuickLookMarkdownToolbar { action in
                                    QuickLook.shared.applyMarkdownAction(action)
                                }
                                Divider()
                            }
                            if let editError {
                                HStack(spacing: 6) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(.orange)
                                    Text(editError)
                                        .lineLimit(2)
                                    Spacer()
                                    Button("Dismiss") { self.editError = nil }
                                        .buttonStyle(.borderless)
                                }
                                .font(.ui(11))
                                .padding(.horizontal, zoomed(14))
                                .padding(.vertical, zoomed(6))
                                .background(.bar)
                                Divider()
                            }
                            if document.truncated && !isEditing {
                                HStack(spacing: 6) {
                                    Image(systemName: "info.circle")
                                    Text("Showing first \(ByteCountFormatter.string(fromByteCount: Int64(QuickLookTextDocument.defaultMaxBytes), countStyle: .file)) of \(ByteCountFormatter.string(fromByteCount: document.totalBytes, countStyle: .file)). Click Open to view the full file.")
                                    Spacer()
                                }
                                .font(.ui(11))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, zoomed(14))
                                .padding(.vertical, zoomed(6))
                                .background(.bar)
                                Divider()
                            }
                            QuickLookTextScrollView(
                                document: document,
                                revision: content.revision &+ localReload,
                                formatted: markdownFormatted,
                                isEditing: isEditing,
                                draftText: $draftText,
                                zoom: zoom,
                                onRegister: { QuickLook.shared.activeTextView = $0 }
                            )
                        }
                    case .system(let systemURL) where systemURL == url:
                        QuickPreview(url: url, revision: content.revision)
                            .onAppear { QuickLook.shared.activeTextView = nil }
                    default:
                        Color(nsColor: .textBackgroundColor)
                            .overlay { ProgressView().controlSize(.small) }
                    }
                } else {
                    Color.clear
                }
            }
            .frame(minWidth: 420, maxWidth: .infinity, minHeight: 280, maxHeight: .infinity)
            .background(Color.black.opacity(0.08))

            Divider()

            HStack(spacing: zoomed(10)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(url?.lastPathComponent ?? "").font(.ui(12.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text(subtitleText).font(.ui(11)).foregroundStyle(.secondary).lineLimit(1)
                }
                .help(url?.path ?? "")
                Spacer()
                if case .text(let doc) = previewBody, doc.url == url {
                    if doc.canFormatMarkdown {
                        Picker("Display Mode", selection: $markdownFormatted) {
                            Text("Formatted").tag(true)
                            Text("Raw").tag(false)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: zoomed(148))
                    }
                    if isEditing {
                        Button(isDirty ? "Cancel" : "Done") {
                            requestExitEdit(closingPanel: false)
                        }
                        .disabled(isSaving)
                        Button(isSaving ? "Saving…" : "Save") {
                            saveEdit(closingAfter: false)
                        }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut("s", modifiers: .command)
                        .disabled(!isDirty || isSaving || draftText.utf8.count > TextFileEditor.byteLimit)
                    } else {
                        Button {
                            if QuickLook.shared.activeTextView?.copySelectionOrAll() == true {
                                copiedFeedback = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copiedFeedback = false }
                            }
                        } label: {
                            Label(copiedFeedback ? "Copied" : "Copy", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                        }
                        .help("Copy selected text, or all text if nothing is selected (⌘C)")

                        let canEditInline = !doc.truncated && doc.totalBytes <= Int64(TextFileEditor.byteLimit)
                        Button("Edit") {
                            beginEdit(url: doc.url)
                        }
                        .disabled(!canEditInline)
                        .help(canEditInline ? "Edit this file inline" : "Files over 1 MB cannot be edited inline — click Open instead")
                    }
                }
                if files.count > 1 && !isEditing {
                    HStack(spacing: 2) {
                        Button { content.step(-1) } label: { Image(systemName: "chevron.left").frame(width: zoomed(24), height: zoomed(22)) }
                            .disabled(content.position == 0).help("Previous (←)")
                        Text("\(content.position + 1) of \(files.count)").font(.ui(11)).monospacedDigit().foregroundStyle(.secondary)
                        Button { content.step(1) } label: { Image(systemName: "chevron.right").frame(width: zoomed(24), height: zoomed(22)) }
                            .disabled(content.position == files.count - 1).help("Next (→)")
                    }
                    .buttonStyle(.borderless)
                }
                if !isEditing {
                    Button("Open") { if let url { NSWorkspace.shared.open(url); close() } }.disabled(url == nil)
                }
            }
            .padding(.horizontal, zoomed(14))
            .padding(.vertical, zoomed(9))
            .background(.bar)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .confirmationDialog(
            "Save changes to “\(editSnapshot?.url.lastPathComponent ?? "this file")”?",
            isPresented: $showingUnsavedAlert,
            titleVisibility: .visible
        ) {
            Button("Save") { saveEdit(closingAfter: pendingCloseAfterDiscard) }
            Button("Discard Changes", role: .destructive) {
                let shouldClose = pendingCloseAfterDiscard
                exitEdit()
                if shouldClose { close() }
            }
            Button("Cancel", role: .cancel) { pendingCloseAfterDiscard = false }
        } message: {
            Text("Your edits haven't been saved yet.")
        }
        .onAppear { installPanelHooks() }
        .onChange(of: isDirty) {
            QuickLook.shared.setDocumentEdited(isDirty)
            installPanelHooks()
        }
        .onChange(of: isEditing) {
            QuickLook.shared.setDocumentEdited(isDirty)
            installPanelHooks()
        }
        .onChange(of: files) { if !isEditing { content.index = 0 } }
        .onChange(of: url, initial: true) {
            if let url {
                content.last = url
                titled(url.lastPathComponent)
                copiedFeedback = false
                if !isEditing, QuickLookTextDocument.previewKind(for: url) == nil {
                    QuickLook.shared.activeTextView = nil
                    previewBody = .system(url)
                }
            }
        }
        .task(id: "\(url?.path ?? "")|\(content.revision)|\(localReload)") {
            guard let url else { facts = ""; previewBody = .loading; return }
            guard !isEditing else { return }
            let result = await Task.detached(priority: .userInitiated) { () -> (String?, QuickLookTextDocument?) in
                let described = await Self.describe(url)
                let textDoc = QuickLookTextDocument.load(url)
                return (described, textDoc)
            }.value
            guard !Task.isCancelled, !isEditing else { return }
            if let found = result.0 {
                facts = found
                if let textDoc = result.1 {
                    previewBody = .text(textDoc)
                } else {
                    QuickLook.shared.activeTextView = nil
                    previewBody = .system(url)
                }
            } else {
                close()
            }
        }
    }

    private var subtitleText: String {
        if isEditing {
            let status = isDirty ? "Unsaved changes" : "Editing"
            return facts.isEmpty ? status : "\(status) · \(facts)"
        }
        return facts
    }

    private func installPanelHooks() {
        QuickLook.shared.onRequestClose = { [self] in
            if isEditing && isDirty {
                pendingCloseAfterDiscard = true
                showingUnsavedAlert = true
                return false
            }
            if isEditing { exitEdit() }
            return true
        }
        QuickLook.shared.onEscapeWhileEditing = { [self] in
            guard isEditing else { return false }
            requestExitEdit(closingPanel: false)
            return true
        }
        QuickLook.shared.onDidClose = { [self] in
            if isEditing { exitEdit() }
        }
    }

    private func beginEdit(url: URL) {
        editError = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try TextFileEditor.load(url) }
            }.value
            switch result {
            case .success(let snapshot):
                editSnapshot = snapshot
                draftText = snapshot.text
                isEditing = true
            case .failure(let error):
                editError = error.localizedDescription
            }
        }
    }

    private func requestExitEdit(closingPanel: Bool) {
        if isDirty {
            pendingCloseAfterDiscard = closingPanel
            showingUnsavedAlert = true
        } else {
            exitEdit()
            if closingPanel { close() }
        }
    }

    private func exitEdit() {
        isEditing = false
        editSnapshot = nil
        draftText = ""
        editError = nil
        isSaving = false
        pendingCloseAfterDiscard = false
        QuickLook.shared.setDocumentEdited(false)
    }

    private func saveEdit(closingAfter: Bool) {
        guard let snapshot = editSnapshot, !isSaving else { return }
        let updatedText = draftText
        let workspace = content.workspace
        isSaving = true
        editError = nil
        Task {
            let planResult = await Task.detached(priority: .userInitiated) {
                Result { try TextFileEditor.preview(snapshot: snapshot, text: updatedText) }
            }.value
            switch planResult {
            case .failure(let error):
                isSaving = false
                editError = error.localizedDescription
            case .success(let plan):
                if let workspace {
                    let job = workspace.run(plan, label: "Save Text")
                    let completed = await job.completion()
                    if completed && job.states.allSatisfy({ $0 == .completed }) {
                        finishSave(url: snapshot.url, closingAfter: closingAfter)
                    } else {
                        isSaving = false
                        let details = job.errors.values.sorted().joined(separator: "\n")
                        editError = details.isEmpty ? "Could not save file. Your edits are still here." : details
                    }
                } else {
                    let execResult = await Task.detached(priority: .userInitiated) {
                        Result { _ = try plan.execute() }
                    }.value
                    switch execResult {
                    case .success:
                        finishSave(url: snapshot.url, closingAfter: closingAfter)
                    case .failure(let error):
                        isSaving = false
                        editError = error.localizedDescription
                    }
                }
            }
        }
    }

    private func finishSave(url: URL, closingAfter: Bool) {
        exitEdit()
        if closingAfter {
            close()
            return
        }
        Task {
            let reloaded = await Task.detached(priority: .userInitiated) { () -> (String?, QuickLookTextDocument?) in
                (await Self.describe(url), QuickLookTextDocument.load(url))
            }.value
            if let f = reloaded.0 { facts = f }
            if let doc = reloaded.1 { previewBody = .text(doc) }
            localReload &+= 1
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
