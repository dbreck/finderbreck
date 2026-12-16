import SwiftUI
import AppKit
import FinderBreckCore

struct TrashSheet: View {
    let workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var items: [BrowserItem] = []
    @State private var selection: Set<URL> = []
    @State private var loading = true
    @State private var error: String?
    @State private var refresh = 0

    private var trashURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
    }

    /// Where restored files go: the folder in front, or the one beside it when that is the Trash itself.
    private var place: URL? {
        let shown = workspace.dual ? [workspace.active.tab.url, workspace.other.tab.url] : [workspace.active.tab.url]
        return shown.first { $0.path != trashURL.path }
    }
    private var totalSize: Int64 {
        items.reduce(0) { $0 + $1.size }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Trash", systemImage: "trash").font(.title2.bold())
                Spacer()
                Text("\(items.count) \(items.count == 1 ? "item" : "items") · \(ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error { Text(error).foregroundStyle(.red).font(.caption) }
            if loading {
                ProgressView("Reading Trash…").frame(maxWidth: .infinity, minHeight: 280)
            } else if items.isEmpty {
                ContentUnavailableView("Trash is empty", systemImage: "trash.slash")
                    .frame(maxWidth: .infinity, minHeight: 280)
            } else {
                Table(items, selection: $selection) {
                    TableColumn("Name") { item in
                        HStack(spacing: 6) {
                            FileIcon(url: item.url, size: 16, isDirectory: item.directory)
                            Text(item.name).lineLimit(1)
                        }
                    }
                    TableColumn("Kind", value: \.kind).width(130)
                    TableColumn("Size") { Text($0.sizeLabel).monospacedDigit() }.width(80)
                    TableColumn("Modified") { Text($0.modified.formatted(date: .abbreviated, time: .shortened)) }.width(140)
                }
                .frame(minHeight: 280)
            }
            HStack {
                Button("Open Trash in Pane") {
                    workspace.active.tab.navigate(trashURL)
                    dismiss()
                }
                if let place {
                    Button("Move to “\(place.displayName)”") {
                        workspace.drop(Array(selection), into: place, move: true)
                        dismiss()
                    }.disabled(selection.isEmpty).help(place.path)
                }
                Button("Delete Selected Permanently", role: .destructive) {
                    deleteSelected()
                }.disabled(selection.isEmpty || workspace.busy)
                Spacer()
                Button("Empty Trash…", role: .destructive) {
                    emptyTrash()
                }.disabled(items.isEmpty || workspace.busy)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 780, height: 480)
        .task(id: refresh) {
            loading = true; error = nil
            let dir = trashURL
            let result = await Task.detached(priority: .userInitiated) { () -> Result<[BrowserItem], Error> in
                Result {
                    let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey, .localizedTypeDescriptionKey]
                    let urls = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
                    return urls.compactMap { url in
                        guard let v = try? url.resourceValues(forKeys: keys) else { return nil }
                        return BrowserItem(url: url, directory: v.isDirectory == true, link: v.isSymbolicLink == true, size: Int64(v.fileSize ?? 0), modified: v.contentModificationDate ?? .distantPast, kind: v.localizedTypeDescription ?? "File")
                    }.sorted { $0.modified > $1.modified }
                }
            }.value
            guard !Task.isCancelled else { return }
            loading = false
            switch result {
            case .success(let list): items = list
            case .failure(let err): error = err.localizedDescription
            }
        }
    }

    private func deleteSelected() {
        let urls = Array(selection)
        guard !urls.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Permanently delete \(urls.count) \(urls.count == 1 ? "item" : "items") from Trash?"
        alert.informativeText = "This cannot be undone."
        alert.addButton(withTitle: "Delete Permanently")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            for url in urls { try FileManager.default.removeItem(at: url) }
            selection = []
            refresh += 1
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func emptyTrash() {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Empty Trash (\(items.count) \(items.count == 1 ? "item" : "items"))?"
        alert.informativeText = "All items in your Trash will be permanently erased and cannot be undone."
        alert.addButton(withTitle: "Empty Trash")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            for item in items { try FileManager.default.removeItem(at: item.url) }
            selection = []
            refresh += 1
        } catch {
            self.error = error.localizedDescription
        }
    }
}
