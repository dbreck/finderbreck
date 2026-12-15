import SwiftUI
import FinderBreckCore

struct SyncReviewSheet: View {
    let workspace: Workspace
    let source: URL
    let destination: URL
    @Environment(\.dismiss) private var dismiss
    @State private var mode: SyncMode = .update
    @State private var preview: SyncPreview?
    @State private var error: String?
    @State private var loading = true
    @State private var includePatterns = ""
    @State private var excludePatterns = ""
    private var filter: SyncFilter {
        func patterns(_ text: String) -> [String] { text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
        return SyncFilter(include: patterns(includePatterns), exclude: patterns(excludePatterns))
    }
    private var previewKey: String { mode.rawValue + "\n" + includePatterns + "\n" + excludePatterns }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Review Folder Sync").font(.title2.bold())
            Text("From: \(source.path)\nTo: \(destination.path)").font(.caption).textSelection(.enabled)
            Picker("Mode", selection: $mode) { ForEach(SyncMode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            TextField("Include patterns, comma-separated (blank = all)", text: $includePatterns)
            TextField("Exclude patterns, comma-separated", text: $excludePatterns)
            Text("Case-sensitive globs: * and ? match names; ** spans folders. No slash matches names anywhere; slash matches relative paths. Excluded folders are skipped entirely. Filtered Mirror retains destination folder containers.").font(.caption).foregroundStyle(.secondary)
            Text(mode == .updateBoth ? "Copy missing entries in both directions and replace differing files with the newer version. Equal-date differences block the plan. No deletions propagate." : mode == .update ? "Copy missing entries and replace different files only when the source is newer. Other destination items stay." : "Make destination contents match source: copy missing entries, replace differing files, and move destination-only entries to Trash.").font(.callout)
            Text("Includes hidden files and package contents. Links are compared without traversal. Old replacements are preserved in Trash. Plans are rechecked; batches are not atomic. Undo receipts are retained in queue history. Resource forks and attributes are not compared. Update Both has no previous-sync baseline and cannot detect independent edits on both sides.").font(.caption).foregroundStyle(.secondary)
            if loading { ProgressView("Comparing contents and building plan…") }
            if let error { Text(error).foregroundStyle(.red) }
            if let preview {
                Text("\(preview.copied) copies · \(preview.replaced) replacements · \(preview.trashed) to Trash")
                List {
                    ForEach(Array(preview.plan.operations.enumerated()), id: \.offset) { _, operation in
                        Text("\(action(operation)): \(operation.source?.path ?? "New folder") → \(operation.destination.path)").font(.caption)
                    }
                    ForEach(preview.blockers, id: \.self) { Text($0).foregroundStyle(.red) }
                    ForEach(preview.skipped, id: \.self) { Text("Keep: " + $0).foregroundStyle(.secondary) }
                }.frame(height: 240)
            }
            HStack {
                Spacer(); Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Queue Reviewed Sync") {
                    if let preview { workspace.run(preview.plan, label: mode.rawValue); dismiss() }
                }.buttonStyle(.borderedProminent)
                    .disabled(loading || preview == nil || preview?.plan.operations.isEmpty == true || preview?.blockers.isEmpty != true)
            }
        }.padding(24).frame(width: 780)
        .task(id: previewKey) {
            loading = true; error = nil; preview = nil
            let selectedMode = mode
            let selectedFilter = filter
            let result = await Task.detached { Result { try FolderSync.preview(source: source, destination: destination, mode: selectedMode, filter: selectedFilter) } }.value
            guard !Task.isCancelled else { return }
            loading = false
            switch result { case .success(let value): preview = value; case .failure(let failure): error = failure.localizedDescription }
        }
    }
    private func action(_ operation: FileOperation) -> String {
        switch operation { case .replace: "Replace (old item to Trash)"; case .trash: "Trash"; case .createDirectory: "New Folder"; default: "Copy" }
    }
}
