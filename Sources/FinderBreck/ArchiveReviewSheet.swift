import SwiftUI
import FinderBreckCore

struct ArchiveRequest: Identifiable { let id = UUID(); let urls: [URL]; let destination: URL; var extract = false; var combined = false }
struct ArchiveReviewSheet: View {
    let workspace: Workspace
    let request: ArchiveRequest
    @Environment(\.dismiss) private var dismiss
    @State private var plan: OperationPlan?
    @State private var error: String?
    @State private var archiveName = "Archive.zip"
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(request.extract ? "Extract Archives" : request.combined ? "Create One ZIP Archive" : "Create ZIP Archives").font(.title2.bold())
            Text("Destination: \(request.destination.path)").textSelection(.enabled)
            if request.combined {
                TextField("Archive name", text: $archiveName)
                Text("Archive root: " + request.urls.map(\.lastPathComponent).joined(separator: ", ")).font(.caption)
                Text("Temporarily copies the selection before compressing. Allow space for both the copied files and the ZIP. Pause/cancel takes effect after this archive finishes.").font(.caption).foregroundStyle(.secondary)
            }
            Text(request.extract ? "ZIP, TAR, TAR.GZ and TAR.BZ2. Extracts regular files and folders into a new folder per archive. Links, unsafe paths, encrypted entries and collisions are refused. Limits: 20 GiB expanded data and 100,000 entries per archive. Permissions and macOS metadata are not restored. Pause/cancel takes effect between archives." : "Includes hidden files and package contents. macOS metadata is stored in __MACOSX. Existing archives are never overwritten. Selected symlinks are refused; links inside folders are preserved. Keep sources unchanged until completion. Pause/cancel takes effect between archives.").font(.caption).foregroundStyle(.secondary)
            if let plan {
                List(Array(plan.operations.enumerated()), id: \.offset) { _, operation in Text(operation.destination.path).font(.caption) }.frame(height: 220)
            } else if error == nil { ProgressView("Checking archive destinations…") }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer(); Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(request.extract ? "Queue Extraction" : "Queue Archives") { if let plan { workspace.run(plan, label: request.extract ? "Extract Archives" : "Create ZIP"); dismiss() } }
                    .buttonStyle(.borderedProminent).disabled(plan == nil || plan?.operations.isEmpty == true)
            }
        }.padding(24).frame(width: 720)
        .onChange(of: archiveName) { plan = nil; error = nil }
        .task(id: archiveName) {
            plan = nil; error = nil
            let urls = request.urls, destination = request.destination, extract = request.extract, combined = request.combined, name = archiveName
            let result = await Task.detached { Result {
                if extract { return try ZipArchive.previewExtraction(sources: urls, destination: destination) }
                if combined { return try ZipArchive.previewBundle(sources: urls, destination: destination, name: name) }
                return try ZipArchive.preview(sources: urls, destination: destination)
            } }.value
            guard !Task.isCancelled else { return }
            switch result { case .success(let value): plan = value; case .failure(let failure): error = failure.localizedDescription }
        }
    }
}
