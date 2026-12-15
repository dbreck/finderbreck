import SwiftUI
import FinderBreckCore

struct TagRequest: Identifiable { let id = UUID(); let urls: [URL] }
struct TagReviewSheet: View {
    let workspace: Workspace
    let request: TagRequest
    @Environment(\.dismiss) private var dismiss
    @State private var names = ""
    @State private var color: FileTags.Color?
    @State private var mode = TagEditMode.add
    @State private var plan: OperationPlan?
    @State private var error: String?
    @State private var loading = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Edit Tags").font(.title2.bold())
            Text("\(request.urls.count) selected items").foregroundStyle(.secondary)
            Picker("Action", selection: $mode) { ForEach(TagEditMode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            TextField("Tag names, separated by commas", text: $names)
            if mode != .remove {
                Picker("Tag color", selection: $color) {
                    Text("Keep existing colors").tag(FileTags.Color?.none)
                    ForEach(FileTags.Color.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
            }
            Text("Add can recolor named tags. Replace All with an empty field clears tags. Later tag or color changes block Undo.").font(.caption).foregroundStyle(.secondary)
            if loading { ProgressView("Reading current tags…") }
            if let error { Text(error).foregroundStyle(.red) }
            if let plan {
                Text("\(plan.operations.count) items will change")
                List(Array(plan.operations.enumerated()), id: \.offset) { _, operation in
                    if case .setTags(let url, _, let before, let after) = operation {
                        VStack(alignment: .leading) {
                            Text(url.path).font(.caption).textSelection(.enabled)
                            Text("Before: " + (before.isEmpty ? "None" : before.map(FileTags.display).joined(separator: ", "))).foregroundStyle(.secondary)
                            Text("After: " + (after.isEmpty ? "None" : after.map(FileTags.display).joined(separator: ", ")))
                        }
                    }
                }.frame(height: 250)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Queue Reviewed Tag Changes") {
                    if let plan { workspace.run(plan, label: "Edit Tags"); dismiss() }
                }.buttonStyle(.borderedProminent).disabled(loading || plan == nil || plan?.operations.isEmpty == true)
            }
        }.padding(24).frame(width: 720)
        .task(id: mode.rawValue + (color?.title ?? "") + "\0" + names) {
            loading = true; error = nil; plan = nil
            let urls = request.urls, tags = names.components(separatedBy: ","), edit = mode, tint = color
            let result = await Task.detached { Result { try FileTags.preview(urls: urls, names: tags, mode: edit, color: tint) } }.value
            guard !Task.isCancelled else { return }
            loading = false
            switch result { case .success(let value): plan = value; case .failure(let failure): error = failure.localizedDescription }
        }
    }
}
