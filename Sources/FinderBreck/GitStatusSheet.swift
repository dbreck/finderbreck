import SwiftUI
import AppKit
import FinderBreckCore

struct GitStatusRequest: Identifiable { let id = UUID(); let directory: URL }
struct GitStatusSheet: View {
    let request: GitStatusRequest
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot: GitStatusSnapshot?
    @State private var error: String?
    @State private var loading = true
    @State private var change: (GitStatus.Action, GitStatusEntry)?
    @State private var difference: String?
    @State private var refresh = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Git Status").font(.title2.bold())
            if let snapshot {
                Text(snapshot.root.path).font(.caption).textSelection(.enabled)
                Text(snapshot.branch).font(.headline)
                Text("\(snapshot.entries.count) changed entries · untracked folders are grouped · submodule changes are omitted").font(.caption).foregroundStyle(.secondary)
                if snapshot.entries.isEmpty { ContentUnavailableView("No changes in this scope", systemImage: "checkmark.circle") }
                else {
                    List(snapshot.entries) { entry in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.path).textSelection(.enabled)
                                if let original = entry.originalPath { Text("From: " + original).font(.caption).foregroundStyle(.secondary) }
                                Text(entry.summary).font(.caption).foregroundStyle(entry.isConflict ? .red : .secondary)
                            }
                            Spacer()
                            Menu("Changes") {
                                Button("Working Diff") { showDiff(entry, snapshot, false) }.disabled(entry.worktreeStatus == "?")
                                Button("Staged Diff") { showDiff(entry, snapshot, true) }.disabled(!entry.canUnstage)
                                Divider()
                                Button("Stage…") { change = (.stage, entry) }.disabled(!entry.canStage)
                                Button("Unstage…") { change = (.unstage, entry) }.disabled(!entry.canUnstage)
                            }.fixedSize().disabled(loading)
                            Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([snapshot.root.appendingPathComponent(entry.path)]) }
                        }
                    }
                }
            }
            if loading { ProgressView("Reading repository…") }
            if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack { Button("Refresh") { refresh += 1 }.disabled(loading); Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).disabled(loading) }
        }.padding(24).frame(width: 780, height: 540)
        .interactiveDismissDisabled(loading)
        .confirmationDialog("Change the Git index?", isPresented: Binding(get: { change != nil }, set: { if !$0 { change = nil } }), presenting: change) { pending in
            Button(pending.0.rawValue) {
                guard let snapshot else { return }
                loading = true; error = nil
                Task {
                    let result = await Task.detached { Result { try GitStatus.apply(pending.0, entry: pending.1, snapshot: snapshot) } }.value
                    loading = false
                    switch result {
                    case .success: refresh += 1
                    case .failure(let failure): error = failure.localizedDescription
                    }
                }
            }
        } message: { pending in
            Text("\(pending.0.rawValue) the entire current file at \(pending.1.path)? This replaces any partial staging. Your working file stays unchanged. Only proceed in a trusted repository.")
        }
        .sheet(isPresented: Binding(get: { difference != nil }, set: { if !$0 { difference = nil } })) {
            VStack {
                ScrollView([.horizontal, .vertical]) {
                    Text(difference ?? "").font(.system(.body, design: .monospaced)).textSelection(.enabled)
                }
                Button("Done") { difference = nil }.keyboardShortcut(.cancelAction)
            }.frame(width: 800, height: 510).padding()
        }
        .task(id: refresh) {
            loading = true; error = nil; snapshot = nil
            let control = GitReadControl(), directory = request.directory
            let result = await withTaskCancellationHandler {
                await Task.detached { Result { try GitStatus.read(at: directory, control: control) } }.value
            } onCancel: { control.cancel() }
            guard !Task.isCancelled else { return }
            loading = false
            switch result { case .success(let value): snapshot = value; case .failure(let failure): error = failure.localizedDescription }
        }
    }
    private func showDiff(_ entry: GitStatusEntry, _ snapshot: GitStatusSnapshot, _ staged: Bool) {
        loading = true; error = nil
        Task {
            let result = await Task.detached { Result { try GitStatus.diff(entry: entry, snapshot: snapshot, staged: staged) } }.value
            loading = false
            switch result {
            case .success(let diff): difference = diff.isEmpty ? "No differences" : diff
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }
}
