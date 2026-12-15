import SwiftUI

struct WorkspacePresetsSheet: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var replacing = false
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Tab Sets").font(.title2.bold())
            Text("Save both panes’ folders, active tabs, views, sorting, filters and panel visibility. File selections and pending transfers are not saved.").foregroundStyle(.secondary)
            HStack {
                TextField("New set name", text: $name)
                Button("Save Current") {
                    if workspace.presets[trimmed] != nil { replacing = true }
                    else { workspace.savePreset(named: trimmed); name = "" }
                }.disabled(trimmed.isEmpty)
            }
            List {
                ForEach(workspace.presets.keys.sorted(), id: \.self) { key in
                    HStack {
                        Text(key); Spacer()
                        Button("Restore") {
                            if let state = workspace.presets[key] { workspace.apply(state) }
                            dismiss()
                        }
                        Button("Remove") { workspace.removePreset(named: key) }
                    }.padding(.vertical, 3)
                }
            }.frame(minHeight: 200)
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
        }.padding(24).frame(width: 580)
        .alert("Replace tab set?", isPresented: $replacing) {
            Button("Cancel", role: .cancel) { }
            Button("Replace") { workspace.savePreset(named: trimmed); name = "" }
        } message: { Text("Replace “\(trimmed)” with the current workspace?") }
    }
}
