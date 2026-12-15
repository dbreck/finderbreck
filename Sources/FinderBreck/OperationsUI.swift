import SwiftUI
import AppKit
import FinderBreckCore

extension Workspace {
    @discardableResult func run(_ plan: OperationPlan, label: String, paused: Bool = false) -> TransferJob {
        transfers.enqueue(plan, label: label, paused: paused)
    }
    func transfer(_ urls: [URL], to destination: URL, move: Bool) {
        guard !urls.isEmpty else { return }
        transferReview = TransferRequest(sources: urls, destination: destination, move: move)
    }
    func confirmMove(_ urls: [URL], to destination: URL) {
        guard !urls.isEmpty else { return }
        let alert = NSAlert(); alert.messageText = "Move \(urls.count) items?"; alert.informativeText = "Destination: \(destination.path)\n\nOriginals will leave their current locations. Existing destination items will never be overwritten."
        alert.addButton(withTitle: "Move"); alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { transfer(urls, to: destination, move: true) }
    }
    func createFolder(_ name: String) {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else { message = "Enter a single valid folder name."; return }
        run(OperationPlan(operations: [.createDirectory(active.tab.url.appendingPathComponent(name))]), label: "Created folder")
    }
    func createFile(_ name: String) {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else { message = "Enter a single valid filename."; return }
        run(OperationPlan(operations: [.createFile(active.tab.url.appendingPathComponent(name))]), label: "New file")
    }
    func createAliases(inOtherPane: Bool = false) {
        do {
            let plan = try FinderAlias.preview(sources: active.tab.selected.map(\.url), destination: inOtherPane ? other.tab.url : nil)
            if !plan.operations.isEmpty { run(plan, label: "Create aliases") }
        } catch { message = error.localizedDescription }
    }
    func createLinks() {
        guard dual else { return }
        let operations = active.tab.selected.map { FileOperation.symbolicLink(source: $0.url, destination: other.tab.url.appendingPathComponent($0.name + " link")) }
        if !operations.isEmpty { run(OperationPlan(operations: operations), label: "Symbolic links") }
    }
    func trashSelection() {
        let urls = active.tab.selected.map(\.url); guard !urls.isEmpty, !busy else { return }
        let alert = NSAlert(); alert.messageText = "Move \(urls.count) \(urls.count == 1 ? "item" : "items") to Trash?"; alert.informativeText = "You can recover these items from Trash."
        alert.addButton(withTitle: "Move to Trash"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        run(OperationPlan(operations: urls.map { .trash(source: $0, identity: try? FileIdentity(url: $0), requireEmpty: false) }), label: "Trash")
    }
    func deleteSelectionPermanently() {
        let urls = active.tab.selected.map(\.url); guard !urls.isEmpty, !busy else { return }
        let names = urls.prefix(5).map(\.lastPathComponent).joined(separator: "\n")
        let more = urls.count > 5 ? "\n…and \(urls.count - 5) more" : ""
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Delete \(urls.count) \(urls.count == 1 ? "item" : "items") immediately?"
        alert.informativeText = "\(names)\(more)\n\nThis permanently deletes the selected items and cannot be undone."
        alert.addButton(withTitle: "Delete Permanently")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            let ops = try urls.map { FileOperation.deletePermanent(source: $0, identity: try FileIdentity(url: $0)) }
            let plan = OperationPlan(operations: ops)
            try plan.validate()
            run(plan, label: "Delete Permanently")
        } catch {
            message = error.localizedDescription
        }
    }
    func performRename(item: BrowserItem, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != item.name else { return }
        let plan = OperationPlan(operations: [.rename(source: item.url, newName: trimmed)])
        do {
            try plan.validate()
            run(plan, label: "Rename")
        } catch {
            message = error.localizedDescription
        }
    }
    func renameSingleItem(_ item: BrowserItem) {
        let alert = NSAlert()
        alert.messageText = "Rename “\(item.name)”"
        alert.informativeText = "Enter a new name."
        let field = NSTextField(string: item.name)
        field.frame = NSRect(x: 0, y: 0, width: 320, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        DispatchQueue.main.async {
            field.currentEditor()?.selectedRange = RenameSelection.range(for: item.name, isDirectory: item.directory)
        }
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        performRename(item: item, to: field.stringValue)
    }
    func createFileFromTemplate(name: String, contents: String) {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
            message = "Enter a single valid filename."; return
        }
        let target = active.tab.url.appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: target.path) else {
            message = "A file named “\(name)” already exists here."; return
        }
        do {
            try Data(contents.utf8).write(to: target, options: .withoutOverwriting)
            active.tab.reload()
            operationLog.insert("Created \(name)", at: 0)
        } catch {
            message = error.localizedDescription
        }
    }
}
struct RenameSheet: View {
    let workspace: Workspace
    let urls: [URL]
    @Environment(\.dismiss) private var dismiss
    @State private var rule = AdvancedRenameRule()
    @State private var date = Date()
    @State private var fileDates: [String: RenameFileDates] = [:]
    @State private var datesLoading = true
    @State private var datesError: String?
    @State private var error: String?
    @State private var presetName = ""
    @State private var presets: [String: AdvancedRenameRule] = [:]
    private var ordered: [URL] { urls.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending } }
    private var preview: Result<OperationPlan, Error> { Result { try rule.preview(urls: ordered, date: date, fileDates: fileDates) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename \(urls.count) items").font(.title2.bold())
            Text("Files are numbered in filename/path order. Transformations run left to right in the order below. Collisions refuse the batch.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Picker("Apply to", selection: $rule.target) { ForEach(RenameTarget.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                Picker("Case", selection: $rule.casing) { ForEach(RenameCase.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
            }
            Grid {
                GridRow { Text("Find"); TextField("Text or pattern", text: $rule.find); Text("Replace"); TextField("Replacement ($1 for regex group)", text: $rule.replacement) }
                GridRow { Text("Prefix"); TextField("Before target", text: $rule.prefix); Text("Suffix"); TextField("After target", text: $rule.suffix) }
            }.textFieldStyle(.roundedBorder)
            HStack {
                Toggle("Regular expression", isOn: $rule.regex)
                Toggle("Number", isOn: $rule.numbered)
                TextField("Start", value: $rule.start, format: .number).frame(width: 55)
                Stepper("Digits: \(rule.digits)", value: $rule.digits, in: 1...12)
                Toggle("Date prefix", isOn: $rule.datePrefix)
            }.font(.caption)
            if rule.datePrefix {
                Picker("Date source", selection: Binding(get: { rule.dateSource ?? .current }, set: { rule.dateSource = $0 })) {
                    ForEach(RenameDateSource.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Text("yyyy-MM-dd in your current time zone. File dates are captured when this review opens; symbolic links use the link’s own dates.").font(.caption).foregroundStyle(.secondary)
                if datesLoading { ProgressView("Reading file dates…") }
                if let datesError { Text(datesError).foregroundStyle(.red) }
            }
            HStack(spacing: 8) {
                ForEach(Array(rule.steps.enumerated()), id: \.element) { index, step in
                    VStack(spacing: 3) {
                        Text(step.rawValue).font(.caption)
                        HStack(spacing: 4) {
                            Button { var order = rule.steps; order.swapAt(index, index - 1); rule.stepOrder = order } label: { Image(systemName: "arrow.left") }.disabled(index == 0).help("Move \(step.rawValue) earlier")
                            Button { var order = rule.steps; order.swapAt(index, index + 1); rule.stepOrder = order } label: { Image(systemName: "arrow.right") }.disabled(index == rule.steps.count - 1).help("Move \(step.rawValue) later")
                        }
                    }.frame(maxWidth: .infinity)
                }
                Button("Reset Order") { rule.stepOrder = nil }
            }
            HStack {
                TextField("Preset name", text: $presetName)
                Button("Save Preset") {
                    presets[presetName] = rule
                    if let data = try? JSONEncoder().encode(presets) { workspace.preferences.set(data, forKey: "renamePresets") }
                }.disabled(presetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Menu("Load Preset") { ForEach(presets.keys.sorted(), id: \.self) { key in Button(key) { if let saved = presets[key] { rule = saved; presetName = key } } } }.disabled(presets.isEmpty)
                Button("Remove Preset") {
                    presets.removeValue(forKey: presetName)
                    if let data = try? JSONEncoder().encode(presets) { workspace.preferences.set(data, forKey: "renamePresets") }
                }.disabled(presets[presetName] == nil)
            }
            List(Array(ordered.enumerated()), id: \.element) { index, url in
                HStack {
                    Text(url.lastPathComponent).frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "arrow.right")
                    Text((try? rule.name(for: url.lastPathComponent, index: index, date: rule.resolvedDate(for: url, fallback: date, fileDates: fileDates))) ?? "Invalid rule")
                        .frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.tint)
                }
            }.frame(height: 240)
            if case .failure(let problem) = preview { Text(problem.localizedDescription).foregroundStyle(.red) }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer(); Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Rename") {
                    do { let plan = try preview.get(); try plan.validate(); workspace.run(plan, label: "Renamed"); dismiss() }
                    catch { self.error = error.localizedDescription }
                }.buttonStyle(.borderedProminent).disabled((try? preview.get().operations.isEmpty) != false || workspace.busy)
            }
        }.padding(24).frame(width: 800)
        .task {
            let inputs = urls
            let result = await Task.detached { Result { try RenameFileDates.read(inputs) } }.value
            guard !Task.isCancelled else { return }
            datesLoading = false
            switch result { case .success(let values): fileDates = values; case .failure(let error): datesError = error.localizedDescription }
        }
        .onAppear {
            if let data = workspace.preferences.data(forKey: "renamePresets"), let saved = try? JSONDecoder().decode([String: AdvancedRenameRule].self, from: data) { presets = saved }
        }
    }
}
struct CompareSheet: View {
    let workspace: Workspace
    let left: URL
    let right: URL
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [ComparisonEntry] = []
    @State private var loading = true
    @State private var error: String?
    @State private var differencesOnly = true
    @State private var compareContents = false
    @State private var mergeRequest: TransferRequest?
    @State private var syncRequest: TransferRequest?
    private var visible: [ComparisonEntry] { entries.filter { !differencesOnly || $0.status != .same } }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Compare Folders").font(.title2.weight(.semibold))
            Text("\(left.path)\n↔ \(right.path)").font(.caption).textSelection(.enabled)
            Text(compareContents ? "Recursive content comparison. Symbolic links compare stored targets without following them." : "Recursive metadata comparison: size and modification date. “Same” does not mean byte-identical. Symbolic links are compared without following them.").font(.caption).foregroundStyle(.secondary)
            Toggle("Compare file contents", isOn: $compareContents)
            if compareContents { Text("Reads regular-file data forks in chunks. Resource forks, extended attributes and permissions are not compared. Files can change after this check.").font(.caption).foregroundStyle(.secondary) }
            Toggle("Show differences only", isOn: $differencesOnly)
            if loading { ProgressView("Comparing…").frame(maxWidth: .infinity, minHeight: 250) }
            else if let error { Text(error).foregroundStyle(.red).frame(minHeight: 250) }
            else {
                Table(visible) {
                    TableColumn("Relative path") { Text($0.relativePath) }
                    TableColumn("Result") { Text(label($0.status)).foregroundStyle($0.status == .same ? Color.secondary : .orange) }.width(150)
                }.frame(height: 300)
                Text("\(entries.count) entries · \(entries.filter { $0.status != .same }.count) differences").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("Merge Left → Right…") { mergeRequest = TransferRequest(sources: [left], destination: right, move: false, merge: true) }
                Button("Merge Right → Left…") { mergeRequest = TransferRequest(sources: [right], destination: left, move: false, merge: true) }
                Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
            HStack {
                Button("Sync Left → Right…") { syncRequest = TransferRequest(sources: [left], destination: right, move: false) }
                Button("Sync Right → Left…") { syncRequest = TransferRequest(sources: [right], destination: left, move: false) }
            }
        }.padding(24).frame(width: 800)
        .sheet(item: $syncRequest) { SyncReviewSheet(workspace: workspace, source: $0.sources[0], destination: $0.destination) }
        .sheet(item: $mergeRequest) { TransferReviewSheet(workspace: workspace, request: $0) }
        .task(id: "\(compareContents)-\(workspace.transfers.jobs.filter { $0.finished }.count)") {
            loading = true; error = nil
            let contents = compareContents
            let result = await Task.detached(priority: .userInitiated) { () -> Result<[ComparisonEntry], Error> in Result { try FolderComparator.compare(left: left, right: right, compareContents: contents) } }.value
            guard !Task.isCancelled else { return }
            loading = false
            switch result { case .success(let values): entries = values; case .failure(let failure): error = failure.localizedDescription }
        }
    }
    private func label(_ status: ComparisonStatus) -> String { switch status { case .same: compareContents ? "Same contents / structure" : "Same metadata"; case .different: "Different"; case .leftOnly: "Left only"; case .rightOnly: "Right only"; case .typeConflict: "Type conflict" } }
}
