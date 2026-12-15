import SwiftUI
import FinderBreckCore

struct PermissionsRequest: Identifiable { let id = UUID(); let urls: [URL] }
struct PermissionsReviewSheet: View {
    let workspace: Workspace
    let request: PermissionsRequest
    @Environment(\.dismiss) private var dismiss
    @State private var mode: UInt16?
    @State private var plan: OperationPlan?
    @State private var error: String?
    @State private var loading = true
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Review Permissions").font(.title2.bold())
            Text("\(request.urls.count) selected items · " + (mode.map { String(format: "%03o", Int($0)) } ?? "Reading…"))
            ForEach(Array([("Owner", 6), ("Group", 3), ("Everyone", 0)].enumerated()), id: \.offset) { _, role in
                HStack {
                    Text(role.0).frame(width: 90, alignment: .leading)
                    ForEach(Array([("Read", 4), ("Write", 2), ("Execute", 1)].enumerated()), id: \.offset) { _, permission in
                        let bit = UInt16(permission.1 << role.1)
                        Toggle(role.0 + " " + permission.0, isOn: Binding(get: { (mode ?? 0) & bit != 0 }, set: { enabled in
                            guard let current = mode else { return }
                            mode = enabled ? current | bit : current & ~bit
                        })).disabled(mode == nil || (role.1 == 6 && permission.1 == 4))
                    }
                }
            }
            Text("Changes apply only to the selected entries, not their contents. Owner Read is required for Undo; folders also require owner Execute. Only your own files/folders without special bits are supported. Symlinks and hard-linked files are refused. ACLs also affect effective access; this editor does not change them.").font(.caption).foregroundStyle(.secondary)
            if loading { ProgressView("Checking permissions…") }
            if let error { Text(error).foregroundStyle(.red) }
            if let plan {
                Text("\(plan.operations.count) items will change")
                List(Array(plan.operations.enumerated()), id: \.offset) { _, operation in
                    if case .setPermissions(let url, let before, let after) = operation {
                        VStack(alignment: .leading) {
                            Text(url.path).font(.caption).textSelection(.enabled)
                            Text(before.octal + " → " + String(format: "%03o", Int(after))).monospaced()
                        }
                    }
                }.frame(height: 220)
            }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Queue Reviewed Permissions") {
                    if let plan { workspace.run(plan, label: "Edit Permissions"); dismiss() }
                }.buttonStyle(.borderedProminent).disabled(loading || plan == nil || plan?.operations.isEmpty == true)
            }
        }.padding(24).frame(width: 760)
        .task(id: mode) {
            loading = true; plan = nil; error = nil
            let urls = request.urls
            guard let desired = mode else {
                guard let first = urls.first else { loading = false; return }
                let result = await Task.detached { Result { try FilePermissions.read(first) } }.value
                guard !Task.isCancelled else { return }
                switch result { case .success(let state): mode = state.mode; case .failure(let failure): error = failure.localizedDescription; loading = false }
                return
            }
            let result = await Task.detached { Result { try FilePermissions.preview(urls: urls, mode: desired) } }.value
            guard !Task.isCancelled else { return }
            loading = false
            switch result { case .success(let value): plan = value; case .failure(let failure): error = failure.localizedDescription }
        }
    }
}
