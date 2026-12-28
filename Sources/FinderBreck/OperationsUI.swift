import SwiftUI
import AppKit
import FinderBreckCore

extension Workspace {
    /// Runs a plan and returns once the tabs have caught up with it. True when everything completed.
    @discardableResult func perform(_ plan: OperationPlan, label: String, paused: Bool = false) async -> Bool {
        await settle(transfers.enqueue(plan, label: label, paused: paused))
    }
    @discardableResult func run(_ plan: OperationPlan, label: String, paused: Bool = false) -> TransferJob {
        let job = transfers.enqueue(plan, label: label, paused: paused)
        Task { await settle(job) }
        return job
    }
    @discardableResult private func settle(_ job: TransferJob) async -> Bool {
        let completed = await job.completion()
        for (operation, state) in zip(job.plan.operations, job.states) where state == .completed { follow(operation) }
        catchUp(with: job.plan)
        note(job.outcome, job: job)
        if !job.cancelRequested, let reason = job.errors.min(by: { $0.key < $1.key })?.value { message = reason }
        return completed
    }
    /// Folders watch themselves, but waiting for the system to say so makes every action feel late.
    private func catchUp(with plan: OperationPlan) {
        let touched = Set(plan.operations.flatMap { [$0.source, $0.destination].compactMap { $0?.deletingLastPathComponent().path } })
        for tab in left.tabs + right.tabs {
            let columns = tab.viewMode == .columns ? tab.columnDirectories.dropLast() : []
            if columns.contains(where: { touched.contains($0.path) }) { tab.refresh() }
            else if touched.contains(tab.url.path) || tab.realLocation.map({ touched.contains($0.path) }) == true { tab.reload() }
        }
    }
    /// Tabs showing a folder that moved go with it. Tabs showing one that was removed step back out.
    private func follow(_ operation: FileOperation) {
        let tabs = (left.tabs + right.tabs)
        switch operation {
        case .rename(let old, _), .move(let old, _), .undoMove(let old, _, _):
            for tab in tabs { tab.follow(old, to: operation.destination) }
        case .trash(let gone, _, _), .deletePermanent(let gone, _):
            for tab in tabs { tab.leave(gone) }
        default: break
        }
    }

    // MARK: Undo

    var undoable: TransferJob? { transfers.jobs.last { $0.canUndo && !$0.isUndo } }
    /// Only what was undone last. A new change ends the chance to redo, as everywhere else.
    var redoable: TransferJob? {
        for job in transfers.jobs.reversed() where job.finished {
            if job.isUndo && job.canUndo { return job }
            if !job.isUndo && !job.isRedo { return nil }
        }
        return nil
    }
    func undo(_ job: TransferJob? = nil) { if let job = job ?? undoable, let reversed = transfers.undoMoves(job) { Task { await settle(reversed) } } }
    func redo() { if let job = redoable, let repeated = transfers.undoMoves(job) { Task { await settle(repeated) } } }

    // MARK: Copying and moving

    static func clipboardFiles() -> [URL] { (NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? [] }
    static var clipboardHasFiles: Bool { NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) }
    static var canPaste: Bool { clipboardHasFiles || clipboardArtwork() != nil }

    /// Opens the review sheet. `drop` and paste go straight ahead when there is nothing to decide.
    func transfer(_ urls: [URL], to destination: URL, move: Bool) {
        guard !urls.isEmpty else { return }
        present(.transfer(TransferRequest(sources: urls, destination: destination, move: move)))
    }
    func drop(_ urls: [URL], into destination: URL, move: Bool) {
        let here = urls.allSatisfy { $0.deletingLastPathComponent().path == destination.path }
        place(urls, into: destination, move: move, policy: here && !move ? .keepBoth : .stop, label: move ? "Move" : "Copy")
    }
    /// Moves within a disk and copies between disks. Option copies, Command moves.
    static func movesOnDrop(_ file: URL, onto folder: URL) -> Bool {
        let flags = NSEvent.modifierFlags
        return !flags.contains(.option) && (flags.contains(.command) || FileCommands.sameVolume(file, folder))
    }
    /// Files dropped on a folder that isn't a list of files: a tab, the path, a favorite.
    @discardableResult func drop(_ urls: [URL], onto folder: URL) -> Bool {
        let files = urls.filter { $0.isFileURL && $0.path != folder.path && !folder.path.hasPrefix($0.path + "/") }
        guard !files.isEmpty else { return false }
        let move = Self.movesOnDrop(files[0], onto: folder)
        if move && files.allSatisfy({ $0.deletingLastPathComponent().path == folder.path }) { return false }
        drop(files, into: folder, move: move)
        return true
    }
    func duplicate(_ urls: [URL]) {
        guard let folder = urls.first?.deletingLastPathComponent() else { return }
        place(urls, into: folder, move: false, policy: .keepBoth, label: "Duplicate")
    }
    /// Starts at once when nothing is in the way. A name that is already taken opens the review sheet.
    func place(_ urls: [URL], into destination: URL, move: Bool, policy: ConflictPolicy = .stop, label: String, started: @escaping () -> Void = {}) {
        guard !urls.isEmpty else { return }
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try TransferPreview.make(sources: urls, destination: destination, move: move, policy: policy) }
            }.value
            switch result {
            case .success(let preview):
                guard !preview.plan.operations.isEmpty else { return }
                started()
                let showing = [left.tab, right.tab].filter { $0.url.path == destination.path }.map { (tab: $0, selection: $0.selection) }
                guard await perform(preview.plan, label: label) else { return }
                let arrived = Set(preview.plan.operations.map(\.destination.path))
                // A long copy must not pull the selection away from whatever the user has moved on to.
                for (tab, selection) in showing where tab.url.path == destination.path && tab.selection == selection { tab.select(paths: arrived) }
            case .failure(FileEngineError.destinationExists):
                transfer(urls, to: destination, move: move)
            case .failure(let error): message = error.localizedDescription
            }
        }
    }

    // MARK: Creating

    /// "New Folder", "New Folder 2"… whichever is free.
    nonisolated static func freeName(for name: String, in folder: URL) -> URL {
        let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name), number = 2
        var info = stat()
        while lstat(candidate.path, &info) == 0 {
            candidate = folder.appendingPathComponent("\(stem) \(number)" + (ext.isEmpty ? "" : "." + ext)); number += 1
        }
        return candidate
    }
    /// Creates the folder first and asks for its name in place. `containing` moves those files into it.
    func newFolder(in folder: URL, tab: BrowserTab, containing urls: [URL] = []) {
        tab.showColumn(folder)
        Task {
            let target = await Task.detached(priority: .userInitiated) { Self.freeName(for: "New Folder", in: folder) }.value
            let moves = urls.map { FileOperation.move(source: $0, destination: target.appendingPathComponent($0.lastPathComponent)) }
            tab.select(paths: [target.path], renaming: true)
            if !(await perform(OperationPlan(operations: [.createDirectory(target)] + moves), label: urls.isEmpty ? "New Folder" : "New Folder with Items")) { tab.renameRequest = nil }
        }
    }
    func newFile(_ template: FileTemplate, in folder: URL, tab: BrowserTab) {
        write(Data(template.contents.utf8), named: template.name, in: folder, tab: tab)
    }
    private func write(_ data: Data, named name: String, in folder: URL, tab: BrowserTab) {
        tab.showColumn(folder)
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { () -> URL in
                    let target = Self.freeName(for: name, in: folder)
                    try data.write(to: target, options: .withoutOverwriting)
                    return target
                }
            }.value
            switch result {
            case .success(let target):
                tab.select(paths: [target.path], renaming: true); tab.reload()
                note("Created “\(target.lastPathComponent)”")
            case .failure(let error): message = error.localizedDescription
            }
        }
    }
    /// Artwork copied from a design tool, a browser or a screenshot, ready to become a file.
    static func clipboardArtwork() -> (name: String, data: Data)? {
        let board = NSPasteboard.general
        guard !clipboardHasFiles else { return nil }
        if let text = board.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), text.hasSuffix("</svg>"),
           text.hasPrefix("<svg") || text.hasPrefix("<?xml") { return ("pasted.svg", Data((text + "\n").utf8)) }
        if let png = board.data(forType: .png) { return ("pasted.png", png) }
        if let tiff = board.data(forType: .tiff), let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) { return ("pasted.png", png) }
        return nil
    }
    func pasteArtwork(_ artwork: (name: String, data: Data), into folder: URL, tab: BrowserTab) { write(artwork.data, named: artwork.name, in: folder, tab: tab) }

    /// Beside each original when `folder` is nil.
    func createAliases(of urls: [URL], in folder: URL? = nil) {
        do {
            let plan = try FinderAlias.preview(sources: urls, destination: folder)
            if !plan.operations.isEmpty { run(plan, label: "Create Alias") }
        } catch { message = error.localizedDescription }
    }
    func createLinks(to urls: [URL], in folder: URL) {
        let here = urls.contains { $0.deletingLastPathComponent().path == folder.path }
        Task {
            let plan = await Task.detached(priority: .userInitiated) {
                OperationPlan(operations: urls.map { .symbolicLink(source: $0, destination: Self.freeName(for: $0.lastPathComponent + (here ? " link" : ""), in: folder)) })
            }.value
            run(plan, label: "Create Symbolic Link")
        }
    }

    // MARK: Removing

    /// No question first: files stay in the Trash, and Undo puts them back.
    func trash(_ items: [BrowserItem], in tab: BrowserTab) {
        guard !items.isEmpty else { return }
        Task {
            let urls = items.map(\.url)
            let keepable = await Task.detached(priority: .userInitiated) { Set(urls.filter(ServerFiles.hasTrash)) }.value
            let kept = items.filter { keepable.contains($0.url) }, lost = items.filter { !keepable.contains($0.url) }
            if !kept.isEmpty { await moveToTrash(kept, in: tab) }
            if !lost.isEmpty { deletePermanently(lost, withoutTrash: true) }
        }
    }
    private func moveToTrash(_ items: [BrowserItem], in tab: BrowserTab) async {
        let urls = items.map(\.url), gone = Set(urls), next = tab.neighbor(of: items)
        do {
            let plan = await Task.detached(priority: .userInitiated) {
                OperationPlan(operations: urls.map { .trash(source: $0, identity: try? FileIdentity(url: $0), requireEmpty: false) })
            }.value
            if await perform(plan, label: "Move to Trash"), let next, tab.selection.isSubset(of: gone) { tab.select(paths: [next.path]) }
        }
    }
    func trashSelection() { trash(active.tab.selected, in: active.tab) }

    func deletePermanently(_ items: [BrowserItem], withoutTrash: Bool = false) {
        let urls = items.map(\.url); guard !urls.isEmpty else { return }
        let names = urls.prefix(5).map(\.lastPathComponent).joined(separator: "\n")
        let more = urls.count > 5 ? "\n…and \(urls.count - 5) more" : ""
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = urls.count == 1 ? "Delete “\(urls[0].lastPathComponent)” immediately?" : "Delete \(urls.count) items immediately?"
        alert.informativeText = (urls.count == 1 ? "" : "\(names)\(more)\n\n") + (withoutTrash ? "This server has no Trash, so this can’t be undone." : "This can’t be undone, and nothing goes to the Trash.")
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            let plan = OperationPlan(operations: try urls.map { .deletePermanent(source: $0, identity: try FileIdentity(url: $0)) })
            try plan.validate()
            run(plan, label: "Delete Immediately")
        } catch { message = error.localizedDescription }
    }
    func deleteSelectionPermanently() { deletePermanently(active.tab.selected) }

    // MARK: Names and tags

    /// False when the file kept its old name.
    @discardableResult func rename(_ item: BrowserItem, to newName: String) async -> Bool {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != item.name else { return false }
        let plan = OperationPlan(operations: [.rename(source: item.url, newName: name)])
        do { try plan.validate() }
        catch FileEngineError.destinationExists { message = "“\(name)” is already taken in this folder. Choose a different name."; return false }
        catch FileEngineError.invalidName { message = "“\(name)” can’t be used as a name. Names can’t contain a slash."; return false }
        catch { message = error.localizedDescription; return false }
        return await perform(plan, label: "Rename")
    }
    /// For places that can't edit a name where it is shown.
    func renameSingleItem(_ item: BrowserItem) {
        let alert = NSAlert()
        alert.messageText = "Rename “\(item.name)”"
        let field = NSTextField(string: item.name)
        field.frame = NSRect(x: 0, y: 0, width: 320, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        DispatchQueue.main.async {
            field.currentEditor()?.selectedRange = RenameSelection.range(for: item.name, isDirectory: item.browsable)
        }
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { await rename(item, to: field.stringValue) }
    }
    func toggleTag(_ color: FileTags.Color, on urls: [URL], adding: Bool) {
        Task {
            let result = await Task.detached(priority: .userInitiated) { Result { try FileTags.preview(urls: urls, color: color, adding: adding) } }.value
            switch result {
            case .success(let plan): if !plan.operations.isEmpty { run(plan, label: adding ? "Add \(color.title) Tag" : "Remove \(color.title) Tag") }
            case .failure(let error): message = error.localizedDescription
            }
        }
    }
}

extension TransferJob {
    private static let undoMark = "Undo: ", redoMark = "Redo: "
    var isUndo: Bool { label.hasPrefix(Self.undoMark) }
    var isRedo: Bool { label.hasPrefix(Self.redoMark) }
    var canUndo: Bool { finished && !undoSubmitted && !undoOperations.isEmpty }
    /// The action's own name, for "Undo Rename" and "Redo Rename".
    var action: String { isUndo || isRedo ? String(label.dropFirst(6)) : label }

    /// What happened, in the words of someone watching.
    var outcome: String {
        let failures = states.filter { $0 == .failed }.count
        if failures > 0 { return "\(action) stopped: \(completedCount) of \(states.count) done" }
        if cancelRequested { return "\(action) cancelled: \(completedCount) of \(states.count) done" }
        if isUndo { return "Undid \(action)" }
        if isRedo { return "Redid \(action)" }
        func things(_ urls: [URL]) -> String { urls.count == 1 ? "“\(urls[0].lastPathComponent)”" : "\(urls.count) items" }
        let sources = plan.operations.compactMap(\.source)
        guard let first = plan.operations.first else { return action }
        let folder = "“\(first.destination.deletingLastPathComponent().lastPathComponent)”"
        switch first {
        case .trash: return "Moved \(things(sources)) to Trash"
        case .deletePermanent: return "Deleted \(things(sources))"
        case .move: return "Moved \(things(sources)) to \(folder)"
        case .copy: return action == "Duplicate" ? "Duplicated \(things(sources))" : "Copied \(things(sources)) to \(folder)"
        case .rename(let source, let name): return plan.operations.count == 1 ? "Renamed “\(source.lastPathComponent)” to “\(name)”" : "Renamed \(plan.operations.count) items"
        case .createDirectory(let url), .createFile(let url): return "Created “\(url.lastPathComponent)”" + (sources.isEmpty ? "" : " with \(things(sources))")
        case .setTags: return "Changed tags on \(things(sources))"
        case .setPermissions: return "Changed permissions on \(things(sources))"
        case .editText, .editHex: return "Saved \(things(sources))"
        default: return "\(action): \(completedCount) done"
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
                    do { let plan = try preview.get(); try plan.validate(); workspace.run(plan, label: "Batch Rename"); dismiss() }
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
