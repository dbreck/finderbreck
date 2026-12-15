import SwiftUI
import FinderBreckCore

struct TransferRequest: Identifiable {
    let id = UUID()
    let sources: [URL]
    let destination: URL
    let move: Bool
    var merge = false
    var policy: ConflictPolicy = .stop
}

struct TransferReviewSheet: View {
    let workspace: Workspace
    let request: TransferRequest
    @Environment(\.dismiss) private var dismiss
    @State private var policy: ConflictPolicy = .stop
    @State private var preview: TransferPreview?
    @State private var error: String?
    @State private var loading = true
    @State private var startPaused = false
    @State private var overrides: [String: ConflictPolicy] = [:]
    @State private var mergeConflicts: [URL] = []
    private var policies: [ConflictPolicy] { ConflictPolicy.allCases.filter { !request.move || $0 != .replace } }
    private var previewKey: String { policy.rawValue + overrides.keys.sorted().map { $0 + (overrides[$0]?.rawValue ?? "") }.joined() }
    init(workspace: Workspace, request: TransferRequest) {
        self.workspace = workspace; self.request = request
        _policy = State(initialValue: request.policy)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(request.merge ? "Review Folder Merge" : request.move ? "Review Move" : "Review Copy").font(.title2.bold())
            Text("To: \(request.destination.path)").textSelection(.enabled)
            if request.merge { Text("Copy missing entries into matching folders. Includes hidden files. Packages and links stay whole. Existing files use the conflict choice below; replacement preserves the old file in Trash. Folder/package replacement is refused.").font(.caption) }
            Picker("Existing names", selection: $policy) {
                ForEach(policies, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if !request.merge || !mergeConflicts.isEmpty {
                DisclosureGroup("Per-item conflict choices") {
                    ScrollView {
                        ForEach(request.merge ? mergeConflicts : request.sources, id: \.self) { source in
                            HStack {
                                Text(source.path).font(.caption).lineLimit(1).help(source.path)
                                Spacer()
                                Picker("Choice", selection: Binding(get: { overrides[source.path] ?? policy }, set: { overrides[source.path] = $0 })) {
                                    ForEach(policies, id: \.self) { Text($0.rawValue).tag($0) }
                                }.labelsHidden().frame(width: 240)
                            }
                        }
                    }.frame(maxHeight: 160)
                    Button("Use default for all") { overrides = [:] }
                }
            }
            Text("Replacement requires an explicit choice and preserves the old item in Trash. Folders are never replaced. The queue rechecks destinations before writing. Copies pause/cancel at native copy callbacks; moves and other actions finish the current item.").font(.caption).foregroundStyle(.secondary)
            Toggle("Add paused (resume from Transfer Queue)", isOn: $startPaused)
            if loading { ProgressView("Checking destinations…") }
            if let error { Text(error).foregroundStyle(.red) }
            if let preview {
                List {
                    ForEach(Array(preview.plan.operations.enumerated()), id: \.offset) { _, operation in
                        VStack(alignment: .leading) {
                            Text(operation.source?.path ?? "")
                            Text("\(isReplacement(operation) ? "Replace →" : "→") \(operation.destination.lastPathComponent)").foregroundStyle(.secondary)
                        }
                    }
                    ForEach(preview.skipped, id: \.self) { Text("Skip: \($0.path)").foregroundStyle(.secondary) }
                }.frame(height: 240)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add to Queue") {
                    if let preview { workspace.run(preview.plan, label: request.merge ? "Folder Merge" : request.move ? "Move" : "Copy", paused: startPaused); dismiss() }
                }.buttonStyle(.borderedProminent).disabled(loading || preview == nil || preview?.plan.operations.isEmpty == true || workspace.operationBusy)
            }
        }.padding(24).frame(width: 680)
        .task {
            guard request.merge, let source = request.sources.first else { return }
            let destination = request.destination
            let result = await Task.detached { Result { try FolderMerge.conflicts(left: source, right: destination) } }.value
            guard !Task.isCancelled else { return }
            if case .success(let conflicts) = result { mergeConflicts = conflicts }
        }
        .task(id: previewKey) {
            loading = true; preview = nil; error = nil
            let selectedPolicy = policy
            let selectedOverrides = overrides
            let result = await Task.detached { () -> Result<TransferPreview, Error> in
                Result {
                    if request.merge { return try FolderMerge.preview(left: request.sources[0], right: request.destination, policy: selectedPolicy, overrides: selectedOverrides) }
                    return try TransferPreview.make(sources: request.sources, destination: request.destination, move: request.move, policy: selectedPolicy, overrides: selectedOverrides)
                }
            }.value
            guard !Task.isCancelled else { return }
            loading = false
            switch result { case .success(let value): preview = value; case .failure(let failure): error = failure.localizedDescription }
        }
    }
    private func isReplacement(_ operation: FileOperation) -> Bool {
        if case .replace = operation { return true }; return false
    }
}

struct TransferQueueSheet: View {
    let queue: TransferQueue
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Transfer Queue").font(.title2.bold())
            Text("FIFO · copy pause/cancel takes effect at the next native copy callback. Moves and other actions finish the current item. Cancelled/failed copies may leave a partial destination; inspect before retrying.").font(.caption).foregroundStyle(.secondary)
            if let error = queue.persistenceError { Text(error).font(.caption).foregroundStyle(.red) }
            Text("History is saved locally. Recovered jobs never restart automatically; inspect interrupted items before Retry Remaining. Clearing history discards undo receipts.").font(.caption).foregroundStyle(.secondary)
            ScrollViewReader { proxy in
            ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
            ForEach(queue.jobs) { job in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(job.label).bold()
                        Text("\(job.completedCount)/\(job.states.count) completed")
                        Spacer()
                        if !job.finished {
                            Button(job.paused ? "Resume" : "Pause") { queue.togglePause(job) }
                            Button("Cancel") { queue.cancel(job) }.disabled(job.cancelRequested)
                        } else {
                            Text(job.states.contains(.failed) ? "Failed" : job.cancelRequested ? "Cancelled" : "Finished").foregroundStyle(.secondary)
                            if job.canRetry { Button("Retry Remaining") { queue.retryRemaining(job) } }
                            if !job.undoOperations.isEmpty && !job.undoSubmitted {
                                Button(job.label.hasPrefix("Undo: ") ? "Redo" : "Undo") { queue.undoMoves(job) }
                            }
                        }
                    }
                    if job.recovered { Text("Recovered history · verify paths before undo or retry").font(.caption).foregroundStyle(.secondary) }
                    if job.estimating { ProgressView("Estimating copy data…").controlSize(.small) }
                    if let total = job.estimatedCopyBytes {
                        Text("Copied data: " + ByteCountFormatter.string(fromByteCount: job.bytesCopied, countStyle: .file) + " of about " + ByteCountFormatter.string(fromByteCount: total, countStyle: .file)).font(.caption)
                        if total > 0 { ProgressView(value: Double(min(job.bytesCopied, total)), total: Double(total)) }
                        Text("Data-fork estimate; excludes metadata and can change if sources change. Item completion below remains authoritative.").font(.caption2).foregroundStyle(.secondary)
                    } else if job.bytesCopied > 0 {
                        Text("Copied data: " + ByteCountFormatter.string(fromByteCount: job.bytesCopied, countStyle: .file) + " · total unavailable").font(.caption)
                    }
                    ProgressView(value: Double(job.completedCount), total: Double(max(1, job.states.count)))
                    ForEach(Array(job.plan.operations.enumerated()), id: \.offset) { index, operation in
                        VStack(alignment: .leading) {
                            Text("\(job.finished && job.states[index] == .pending ? "Not started" : job.states[index].rawValue.capitalized): \(operation.destination.path)")
                            if let error = job.errors[index] { Text(error).foregroundStyle(.red) }
                        }.font(.caption).textSelection(.enabled)
                    }
                    if job.paused { Text("Paused · current copy at next callback; other actions finish current item").font(.caption) }
                }.padding(.vertical, 6).id(job.id)
                    .accessibilityElement(children: .contain)
                Divider()
            }
            }.padding(12)
            }
            .task {
                await Task.yield()
                if let job = queue.jobs.first(where: { !$0.finished }) ?? queue.jobs.last { proxy.scrollTo(job.id, anchor: .top) }
            }
            .onChange(of: queue.jobs.count) { if let job = queue.jobs.last { proxy.scrollTo(job.id, anchor: .top) } }
            }
            HStack { Button("Clear Finished") { queue.clearFinished() }; Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
        }.padding(24).frame(width: 820, height: 520)
    }
}
