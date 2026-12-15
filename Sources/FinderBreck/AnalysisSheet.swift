import SwiftUI
import FinderBreckCore

enum AnalysisMode: Sendable { case size, checksum, duplicates }
struct AnalysisRequest: Identifiable { let id = UUID(); let url: URL; let mode: AnalysisMode }
private enum AnalysisValue: Sendable { case size(FolderSizeResult), checksum([ChecksumResult]), duplicates(DuplicateResult) }
struct AnalysisSheet: View {
    let request: AnalysisRequest
    @Environment(\.dismiss) private var dismiss
    @State private var value: AnalysisValue?
    @State private var error: String?
    @State private var algorithm: ChecksumAlgorithm? = .sha256
    @State private var expected = ""
    @State private var sortAllocated = false
    @State private var browseURL: URL?
    @State private var history: [URL] = []
    @State private var generation = 0
    @State private var selectedSizePath: String?
    private var currentURL: URL { browseURL ?? request.url }
    private var taskKey: String { currentURL.path + "\0" + (algorithm?.rawValue ?? "all") + "\0\(generation)" }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(request.mode == .size ? "Folder Size" : request.mode == .duplicates ? "Duplicate File Candidates" : "File Checksums").font(.title2.bold())
            Text(currentURL.path).font(.caption).textSelection(.enabled)
            if request.mode == .size {
                HStack {
                    Button("Back") { browseURL = history.removeLast() }.disabled(history.isEmpty)
                    Button("Refresh") { generation += 1 }
                }
            }
            if request.mode == .checksum {
                Picker("Algorithm", selection: $algorithm) {
                    ForEach(ChecksumAlgorithm.allCases) { Text($0.rawValue).tag(Optional($0)) }
                    Text("All algorithms").tag(ChecksumAlgorithm?.none)
                }
            }
            if value == nil && error == nil { ProgressView("Reading files…") }
            if let error { Text(error).foregroundStyle(.red) }
            if case .checksum(let results) = value {
                ForEach(results) { result in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(result.algorithm.rawValue).font(.headline)
                            Spacer()
                            Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(result.digest, forType: .string) }.help("Copy " + result.algorithm.rawValue)
                        }
                        Text(result.digest.count > 64 ? String(result.digest.prefix(64)) + "\n" + String(result.digest.dropFirst(64)) : result.digest).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                    }
                }
                TextField("Compare to checksum", text: $expected).help("Hexadecimal checksum; case and whitespace are ignored")
                if !expected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let matches = results.filter { $0.matches(expected) }
                    Text(matches.isEmpty ? "No matching checksum" : "Matches " + matches.map { $0.algorithm.rawValue }.joined(separator: ", "))
                        .foregroundStyle(matches.isEmpty ? Color.orange : Color.green)
                }
                Text("Regular-file data fork only. Metadata and resource forks are excluded; detected changes during the read refuse the result. MD5 and SHA-1 are provided for compatibility with existing checksums.").font(.caption).foregroundStyle(.secondary)
            }
            if case .size(let result) = value {
                Text("\(ByteCountFormatter.string(fromByteCount: result.total.logicalBytes, countStyle: .file)) · \(result.total.files) files · \(result.total.folders) folders · \(result.total.links) links")
                Text("Allocated to regular files: " + ByteCountFormatter.string(fromByteCount: result.total.allocatedBytes, countStyle: .file))
                Text("Includes hidden files and packages. Links are not followed; hard links count per path. Allocation uses filesystem block counts for regular files only, excludes directory overhead and may count shared clone blocks more than once. This is not reclaimable space. Files may change during the scan.").font(.caption).foregroundStyle(.secondary)
                Picker("Largest first", selection: $sortAllocated) {
                    Text("Logical bytes").tag(false)
                    Text("Allocated bytes").tag(true)
                }.pickerStyle(.segmented)
                HStack {
                    Button("Browse Selected Folder") {
                        if let row = result.children.first(where: { $0.id == selectedSizePath && $0.directory }) {
                            history.append(currentURL); browseURL = row.url
                        }
                    }.disabled(!result.children.contains { $0.id == selectedSizePath && $0.directory })
                    Spacer()
                }
                Table(result.children.sorted {
                    let a = sortAllocated ? $0.summary.allocatedBytes : $0.summary.logicalBytes
                    let b = sortAllocated ? $1.summary.allocatedBytes : $1.summary.logicalBytes
                    return a == b ? $0.url.path < $1.url.path : a > b
                }, selection: $selectedSizePath) {
                    TableColumn("Name") { row in
                        if row.directory {
                            Label(row.url.lastPathComponent, systemImage: "folder")
                        } else { Text(row.url.lastPathComponent) }
                    }
                    TableColumn("Logical bytes") { Text(String($0.summary.logicalBytes)).monospacedDigit() }.width(130)
                    TableColumn("Allocated bytes") { Text(String($0.summary.allocatedBytes)).monospacedDigit() }.width(130)
                    TableColumn("Files") { Text(String($0.summary.files)) }.width(70)
                }.frame(height: 300)
                if !result.total.warnings.isEmpty { Text("Partial result; some items could not be counted:\n" + result.total.warnings.joined(separator: "\n")).font(.caption).foregroundStyle(.orange).lineLimit(5).help(result.total.warnings.joined(separator: "\n")) }
            }
            if case .duplicates(let result) = value {
                Text("\(result.groups.count) matching groups · \(result.scannedFiles) files scanned · \(result.hashedFiles) files hashed")
                Text("Same size and SHA-256 data-fork hash. Metadata is excluded; hard links count per path. Includes hidden files and package contents, skips symlinks. Results can become stale. Review files before removing anything.").font(.caption).foregroundStyle(.secondary)
                List(result.groups) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(group.files.count) files · \(group.size) bytes each").font(.headline)
                        ForEach(group.files, id: \.self) { url in
                            HStack {
                                Text(url.path).font(.caption).textSelection(.enabled)
                                Spacer()
                                Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                            }
                        }
                    }
                }.frame(height: 320)
                if !result.warnings.isEmpty { Text("Partial result: " + result.warnings.joined(separator: "\n")).font(.caption).foregroundStyle(.orange).lineLimit(4).help(result.warnings.joined(separator: "\n")) }
            }
            HStack { Spacer(); Button(value == nil && error == nil ? "Cancel" : "Done") { dismiss() }.keyboardShortcut(.cancelAction) }
        }.padding(24).frame(width: 760)
        .task(id: taskKey) {
            value = nil; error = nil; selectedSizePath = nil
            let url = currentURL, mode = request.mode, algorithms = algorithm.map { [$0] } ?? ChecksumAlgorithm.allCases
            let worker = Task.detached(priority: .userInitiated) { () throws -> AnalysisValue in
                switch mode {
                case .size: return .size(try FolderSize.browse(url, isCancelled: { Task.isCancelled }))
                case .duplicates: return .duplicates(try DuplicateFiles.find(in: url, isCancelled: { Task.isCancelled }))
                case .checksum: return .checksum(try FileDigest.calculate(url, algorithms: algorithms, isCancelled: { Task.isCancelled }))
                }
            }
            let result = await withTaskCancellationHandler { await worker.result } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            switch result { case .success(let output): value = output; case .failure(let failure): error = failure.localizedDescription }
        }
    }
}
