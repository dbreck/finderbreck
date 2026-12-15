import SwiftUI
import FinderBreckCore

struct TextEditorRequest: Identifiable { let id = UUID(); let url: URL; var hex = false }
@MainActor enum UnsavedFileEditors { static var ids = Set<UUID>() }
struct TextEditorSheet: View {
    let workspace: Workspace
    let request: TextEditorRequest
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot: TextFileSnapshot?
    @State private var hexSnapshot: HexFileSnapshot?
    @State private var originalText = ""
    @State private var text = ""
    @State private var error: String?
    @State private var saving = false
    @State private var queuedSave: TransferJob?
    @State private var discard = false
    private var dirty: Bool { (snapshot != nil || hexSnapshot != nil) && text != originalText }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text((request.hex ? "Edit Hex · " : "Edit Text · ") + request.url.lastPathComponent).font(.title2.bold())
            Text(request.url.path).font(.caption).textSelection(.enabled)
            if snapshot != nil || hexSnapshot != nil {
                PlainTextEditor(text: $text, editable: !saving)
                    .frame(minHeight: 350).border(.separator)
                Text((request.hex ? "Hex · " + ((try? HexFileEditor.parse(text)).map { "\($0.count) bytes" } ?? "invalid byte sequence") : "UTF-8 · \(text.utf8.count) bytes") + (dirty ? " · Unsaved changes" : "")).font(.caption).foregroundStyle(.secondary)
            } else if error == nil { ProgressView("Reading file…") }
            if request.hex { Text("Enter pairs of hexadecimal digits separated by spaces or newlines. 16 bytes per formatted line; 64 KiB maximum. Adding or removing pairs changes file length.").font(.caption).foregroundStyle(.secondary) }
            Text("Save refuses changes made by another app. The original is kept in Trash for Undo. Saved edits remain in local transfer history until cleared.").font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            if let queuedSave, !queuedSave.finished {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(queuedSave.states.contains(.running) ? "Saving…" : "Waiting for the transfer queue…").font(.caption)
                    Button("Cancel Queued Save") { workspace.transfers.cancel(queuedSave) }.disabled(queuedSave.states.contains(.running))
                }
            }
            HStack {
                Button(dirty ? "Discard…" : "Close") { if dirty { discard = true } else { dismiss() } }.disabled(saving)
                Spacer()
                Button("Save via Queue") { save() }.keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent).disabled(!dirty || saving || text.utf8.count > (request.hex ? HexFileEditor.byteLimit * 4 : TextFileEditor.byteLimit))
            }
        }.padding(24).frame(width: 800, height: request.hex ? 640 : 570)
        .interactiveDismissDisabled(dirty || saving)
        .onChange(of: text) { error = nil }
        .onChange(of: queuedSave?.finished) { finishSaveIfReady() }
        .onChange(of: dirty) { if dirty { UnsavedFileEditors.ids.insert(request.id) } else { UnsavedFileEditors.ids.remove(request.id) } }
        .onDisappear { UnsavedFileEditors.ids.remove(request.id) }
        .confirmationDialog("Discard unsaved changes?", isPresented: $discard) {
            Button("Discard Changes", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) { }
        }
        .task {
            let url = request.url
            if request.hex {
                let result = await Task.detached { Result { try HexFileEditor.load(url) } }.value
                guard !Task.isCancelled else { return }
                switch result {
                case .success(let value): hexSnapshot = value; originalText = HexFileEditor.format(value.data); text = originalText
                case .failure(let failure): error = failure.localizedDescription
                }
            } else {
                let result = await Task.detached { Result { try TextFileEditor.load(url) } }.value
                guard !Task.isCancelled else { return }
                switch result {
                case .success(let value): snapshot = value; originalText = value.text; text = originalText
                case .failure(let failure): error = failure.localizedDescription
                }
            }
        }
    }
    private func save() {
        guard snapshot != nil || hexSnapshot != nil else { return }
        let textSnapshot = snapshot, bytesSnapshot = hexSnapshot
        saving = true; error = nil
        let edited = text
        Task {
            let result = await Task.detached { Result {
                if let bytesSnapshot { return try HexFileEditor.preview(snapshot: bytesSnapshot, text: edited) }
                return try TextFileEditor.preview(snapshot: textSnapshot!, text: edited)
            } }.value
            switch result {
            case .success(let plan): queuedSave = workspace.run(plan, label: request.hex ? "Save Hex" : "Save Text"); finishSaveIfReady()
            case .failure(let failure): saving = false; error = failure.localizedDescription
            }
        }
    }
    private func finishSaveIfReady() {
        guard let job = queuedSave, job.finished else { return }
        if job.states.allSatisfy({ $0 == .completed }) { dismiss() }
        else {
            saving = false
            error = job.errors.values.sorted().joined(separator: "\n")
            if error?.isEmpty != false { error = "Save cancelled. Your edits are still here." }
            queuedSave = nil
        }
    }
}
