import SwiftUI
import Darwin
import FinderBreckCore

struct ProcessViewerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot: ProcessSnapshot?
    @State private var error: String?
    @State private var refreshing = false
    @State private var generation = 0
    @State private var query = ""
    @State private var mine = true
    @State private var sort = "CPU"
    @State private var selection: Int32?
    private var entries: [ProcessEntry] {
        let numericPID = Int32(query.trimmingCharacters(in: .whitespacesAndNewlines))
        return (snapshot?.entries ?? []).filter { entry in
            (!mine || entry.uid == getuid()) && (numericPID.map { entry.pid == $0 } ?? (query.isEmpty || entry.command.localizedCaseInsensitiveContains(query)))
        }.sorted { a, b in
            switch sort {
            case "CPU": if a.cpuPercent != b.cpuPercent { return a.cpuPercent > b.cpuPercent }
            case "Memory": if a.residentBytes != b.residentBytes { return a.residentBytes > b.residentBytes }
            case "Name": if a.name != b.name { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
            default: break
            }
            return a.pid < b.pid
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Processes").font(.title2.bold())
            HStack {
                TextField("Filter name or exact PID", text: $query)
                Toggle("My processes", isOn: $mine)
                Picker("Sort", selection: $sort) { ForEach(["CPU", "Memory", "Name", "PID"], id: \.self) { Text($0) } }.frame(width: 160)
            }
            Table(entries, selection: $selection) {
                TableColumn("Name") { Text($0.name) }
                TableColumn("PID") { Text(String($0.pid)).monospacedDigit() }.width(65)
                TableColumn("CPU %") { Text($0.cpuPercent, format: .number.precision(.fractionLength(1))).monospacedDigit() }.width(65)
                TableColumn("Resident memory") { Text(ByteCountFormatter.string(fromByteCount: $0.residentBytes, countStyle: .memory)).monospacedDigit() }.width(125)
                TableColumn("State") { Text($0.state) }.width(65)
            }.frame(height: 330)
            if let selected = snapshot?.entries.first(where: { $0.pid == selection }) {
                Text("\(selected.command)\nPID \(selected.pid) · Parent \(selected.parentPID) · UID \(selected.uid)").font(.caption).textSelection(.enabled)
            }
            if let snapshot { Text("\(entries.count) shown · captured \(snapshot.capturedAt.formatted(date: .omitted, time: .standard))").font(.caption).foregroundStyle(.secondary) }
            Text("Read-only snapshot from macOS ps. CPU is ps's reported percentage; resident memory is not total allocation. Values are not a live graph. Command arguments are not collected.").font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack { Button("Refresh") { generation += 1 }.disabled(refreshing); if refreshing { ProgressView().controlSize(.small) }; Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
        }.padding(24).frame(width: 900)
        .task(id: generation) {
            refreshing = true; error = nil
            let result = await Task.detached { Result { try ProcessSnapshot.read() } }.value
            guard !Task.isCancelled else { return }
            refreshing = false
            switch result { case .success(let value): snapshot = value; case .failure(let failure): error = failure.localizedDescription }
        }
    }
}
