import SwiftUI
import AppKit
import FinderBreckCore

enum SearchScope: Hashable {
    case currentFolder
    case home
    case computer
    case servers
    case custom(URL)
}

struct SavedSearchPreset: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var criteria: [SearchCriterion]
    var useSpotlight: Bool
    var includeHidden: Bool
}

struct SearchSheet: View {
    let workspace: Workspace
    let root: URL
    @Environment(\.dismiss) private var dismiss
    @Bindable private var theme = AppTheme.shared

    @State private var scope: SearchScope = .currentFolder
    @State private var customFolder: URL?
    @State private var criteria: [SearchCriterion] = [SearchCriterion(field: .name)]
    @State private var useSpotlight = false
    @State private var recursive = true
    @State private var includeHidden = false
    @State private var includePackages = false
    @State private var caseSensitive = false

    @State private var result: FileSearchResult?
    @State private var selection: Set<String> = []
    @State private var sortOrder = [KeyPathComparator(\SearchMatchItem.name)]
    @State private var previewURL: URL?
    @State private var error: String?
    @State private var searching = false
    @State private var task: Task<Void, Never>?
    @State private var savedSearches: [SavedSearchPreset] = []

    private var activeRoot: URL {
        switch scope {
        case .currentFolder: return root
        case .home: return FileManager.default.homeDirectoryForCurrentUser
        case .computer: return URL(fileURLWithPath: "/")
        case .servers: return URL(fileURLWithPath: "/Volumes")
        case .custom(let url): return url
        }
    }

    private var sortedResults: [SearchMatchItem] {
        (result?.richItems ?? []).sorted(using: sortOrder)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top Scope & Action Bar
            HStack(spacing: 8) {
                scopePill("“\(root.lastPathComponent.isEmpty ? "Macintosh HD" : root.lastPathComponent)”", target: .currentFolder)
                scopePill("Home", target: .home)
                scopePill("Computer", target: .computer)
                scopePill("Servers", target: .servers)
                Button {
                    pickCustomFolder()
                } label: {
                    let isCustom: Bool = { if case .custom = scope { return true }; return false }()
                    Text(customFolder.map { "“\($0.lastPathComponent)”" } ?? "Other…")
                        .font(.system(size: 11.5, weight: isCustom ? .semibold : .regular))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .foregroundStyle(isCustom ? .white : .primary)
                        .background(isCustom ? theme.accentColor : Color.primary.opacity(0.08), in: .rect(cornerRadius: 6))
                }
                .buttonStyle(.plain)

                Spacer()

                Menu("Saved") {
                    Button("Save Current Search…") { saveCurrentSearch() }
                    if !savedSearches.isEmpty { Divider() }
                    ForEach(savedSearches) { preset in
                        Button(preset.name) {
                            criteria = preset.criteria
                            useSpotlight = preset.useSpotlight
                            includeHidden = preset.includeHidden
                            start()
                        }
                    }
                    if !savedSearches.isEmpty {
                        Divider()
                        Menu("Delete Saved") {
                            ForEach(savedSearches) { preset in
                                Button(preset.name, role: .destructive) { deleteSavedSearch(preset.id) }
                            }
                        }
                    }
                }
                .controlSize(.small)
                .fixedSize()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)

            Divider()

            // Criteria Builder Rows
            VStack(spacing: 6) {
                ForEach(Array($criteria.enumerated()), id: \.element.id) { idx, $criterion in
                    CriterionRow(
                        criterion: $criterion,
                        autoFocus: idx == 0,
                        canRemove: criteria.count > 1,
                        onAdd: { criteria.append(nextDefaultCriterion()) },
                        onRemove: { criteria.removeAll { $0.id == criterion.id } },
                        onSubmit: { start() }
                    )
                }

                HStack(spacing: 12) {
                    Picker("Engine", selection: $useSpotlight) {
                        Text("Deep Scan").tag(false)
                        Text("Spotlight (Fast)").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 210)
                    .help("Spotlight searches indexed folders instantly; Deep Scan inspects unindexed/hidden files directly.")

                    Toggle("Subfolders", isOn: $recursive).disabled(useSpotlight)
                    Toggle("Hidden", isOn: $includeHidden)
                    Toggle("Packages", isOn: $includePackages).disabled(useSpotlight)
                    Toggle("Case-sensitive", isOn: $caseSensitive).disabled(useSpotlight)

                    Spacer()

                    if searching {
                        ProgressView().controlSize(.small)
                        Button("Stop") {
                            task?.cancel(); searching = false; error = "Search cancelled."
                        }.controlSize(.small)
                    }
                    Button("Find") { start() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(searching)
                }
                .font(.caption)
                .padding(.top, 4)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.quaternary.opacity(0.18))

            if let error {
                Text(error).font(.caption).foregroundStyle(.red).padding(.horizontal, 16).padding(.vertical, 6)
            }

            Divider()

            // Sortable Results Table
            Table(sortedResults, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Name", value: \.name) { item in
                    HStack(spacing: 6) {
                        FileIcon(url: item.url, size: 16, isDirectory: item.isDirectory)
                        Text(item.name).lineLimit(1)
                        TagDotsView(colors: item.tagColors, dotSize: 6)
                    }
                }.width(min: 180, ideal: 250)

                TableColumn("Date Modified") { item in
                    Text(item.modified?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                        .foregroundStyle(.secondary)
                }.width(135)

                TableColumn("Kind", value: \.kind) { item in
                    Text(item.kind).foregroundStyle(.secondary).lineLimit(1)
                }.width(120)

                TableColumn("Size") { item in
                    Text(item.isDirectory ? "—" : ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }.width(80)

                TableColumn("Path") { item in
                    Text(PathFormatter.format(item.url.deletingLastPathComponent(), as: .tilde))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }.width(min: 180, ideal: 260)

                TableColumn("Date Created") { item in
                    Text(item.created?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                        .foregroundStyle(.secondary)
                }.width(130)
            }
            .contextMenu(forSelectionType: String.self) { ids in
                let urls = ids.map { URL(fileURLWithPath: $0) }
                Button("Open") { for u in urls { NSWorkspace.shared.open(u) } }
                OpenWithSubmenu(urls: urls) { error = $0 }
                Button("Quick Look") { previewURL = urls.first }
                Divider()
                Button("Reveal in Active Pane") {
                    if let first = urls.first {
                        workspace.active.tab.navigate(first.deletingLastPathComponent())
                        workspace.active.tab.selection = [first]
                        dismiss()
                    }
                }
                Button("Open Enclosing Folder in New Tab") {
                    if let first = urls.first {
                        workspace.active.add(first.deletingLastPathComponent())
                        dismiss()
                    }
                }
                Menu("Copy Path") {
                    ForEach(PathCopyFormat.allCases) { style in
                        Button(style.rawValue) { workspace.copyPaths(as: style, urls: urls) }
                    }
                }
                Divider()
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting(urls) }
            } primaryAction: { ids in
                if let first = ids.first {
                    let url = URL(fileURLWithPath: first)
                    if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                        workspace.active.tab.navigate(url)
                        dismiss()
                    } else {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            .frame(minHeight: 280)

            Divider()

            // Footer
            HStack(spacing: 10) {
                if let result {
                    Text("\(result.items.count) \(result.items.count == 1 ? "item" : "items") · \(result.scanned) scanned" + (result.limited ? " · limit reached" : ""))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("0 items · Searching \(PathFormatter.format(activeRoot, as: .tilde))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Quick Look") {
                    if let path = selection.first { previewURL = URL(fileURLWithPath: path) }
                }.disabled(selection.isEmpty)
                Button("Reveal in Pane") {
                    if let path = selection.sorted().first {
                        let url = URL(fileURLWithPath: path)
                        workspace.active.tab.navigate(url.deletingLastPathComponent())
                        workspace.active.tab.selection = [url]
                        dismiss()
                    }
                }.disabled(selection.isEmpty)
                Button("Copy Path") {
                    let urls = selection.map { URL(fileURLWithPath: $0) }
                    workspace.copyPaths(as: .posix, urls: urls)
                }.disabled(selection.isEmpty)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
        }
        .frame(width: 980, height: 640)
        .onAppear { loadSavedSearches() }
        .onDisappear { task?.cancel() }
        .onChange(of: scope) {
            if scope == .computer || scope == .home { useSpotlight = true }
        }
        .sheet(item: Binding(get: { previewURL.map(PreviewTarget.init) }, set: { previewURL = $0?.url })) { target in
            VStack {
                QuickPreview(url: target.url, revision: "search").frame(minWidth: 700, minHeight: 500)
                Button("Done") { previewURL = nil }.keyboardShortcut(.cancelAction)
            }.padding()
        }
    }

    private func scopePill(_ label: String, target: SearchScope) -> some View {
        let selected = scope == target
        return Button {
            scope = target
        } label: {
            Text(label)
                .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .foregroundStyle(selected ? .white : .primary)
                .background(selected ? theme.accentColor : Color.primary.opacity(0.08), in: .rect(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    private func nextDefaultCriterion() -> SearchCriterion {
        let used = Set(criteria.map(\.field))
        let order: [SearchCriterionField] = [.ext, .content, .kind, .tag, .labelColor, .size, .modified, .created, .opened, .name]
        let pick = order.first { !used.contains($0) } ?? .name
        return SearchCriterion(field: pick)
    }

    private func pickCustomFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.directoryURL = activeRoot
        if panel.runModal() == .OK, let url = panel.url {
            customFolder = url
            scope = .custom(url)
        }
    }

    private func start() {
        task?.cancel()
        var query = FileSearchQuery(root: activeRoot)
        query.criteria = criteria
        query.useSpotlight = useSpotlight
        query.recursive = recursive
        query.includeHidden = includeHidden
        query.includePackages = includePackages
        query.caseSensitive = caseSensitive

        searching = true; result = nil; selection = []; error = nil
        task = Task {
            let worker = Task.detached(priority: .userInitiated) {
                try FileSearch.run(query, isCancelled: { Task.isCancelled })
            }
            let answer = await withTaskCancellationHandler { await worker.result } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            searching = false
            switch answer {
            case .success(let value): result = value
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }

    private func loadSavedSearches() {
        if let data = workspace.preferences.data(forKey: "savedSearches"),
           let decoded = try? JSONDecoder().decode([SavedSearchPreset].self, from: data) {
            savedSearches = decoded
        }
    }

    private func saveCurrentSearch() {
        let alert = NSAlert()
        alert.messageText = "Save Search"
        alert.informativeText = "Give this search filter a name."
        let field = NSTextField(string: criteria.first?.textValue ?? "My Search")
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Save"); alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            let title = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return }
            savedSearches.append(SavedSearchPreset(name: title, criteria: criteria, useSpotlight: useSpotlight, includeHidden: includeHidden))
            if let data = try? JSONEncoder().encode(savedSearches) {
                workspace.preferences.set(data, forKey: "savedSearches")
            }
        }
    }

    private func deleteSavedSearch(_ id: UUID) {
        savedSearches.removeAll { $0.id == id }
        if let data = try? JSONEncoder().encode(savedSearches) {
            workspace.preferences.set(data, forKey: "savedSearches")
        }
    }
}

private struct CriterionRow: View {
    @Binding var criterion: SearchCriterion
    var autoFocus: Bool = false
    let canRemove: Bool
    let onAdd: () -> Void
    let onRemove: () -> Void
    let onSubmit: () -> Void
    @FocusState private var textFocused: Bool

    private static let selectableColors: [FileTags.Color] = [.red, .orange, .yellow, .green, .blue, .purple, .gray]

    var body: some View {
        HStack(spacing: 8) {
            Picker("Field", selection: $criterion.field) {
                ForEach(SearchCriterionField.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden()
            .frame(width: 125)

            switch criterion.field {
            case .name, .tag:
                Picker("Match", selection: $criterion.textMode) {
                    ForEach(TextMatchMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().frame(width: 125)
                TextField(criterion.field == .name ? "Filename or pattern…" : "Tag name…", text: $criterion.textValue)
                    .textFieldStyle(.roundedBorder)
                    .focused($textFocused)
                    .onSubmit(onSubmit)
                    .onAppear { if autoFocus { textFocused = true } }

            case .ext:
                Picker("Is", selection: $criterion.negated) {
                    Text("is").tag(false)
                    Text("is not").tag(true)
                }.labelsHidden().frame(width: 90)
                TextField("e.g. php, css, png, webp", text: $criterion.textValue)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(onSubmit)

            case .content:
                Text("contains").font(.caption).foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
                TextField("Text inside file…", text: $criterion.textValue)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(onSubmit)

            case .kind:
                Text("is").font(.caption).foregroundStyle(.secondary)
                Picker("Kind", selection: $criterion.kindValue) {
                    ForEach(SearchKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().frame(width: 150)
                Spacer()

            case .labelColor:
                Text("is").font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 7) {
                    ForEach(Self.selectableColors, id: \.self) { c in
                        Button { criterion.colorValue = c } label: {
                            ZStack {
                                Circle().fill(c.swiftUIColor).frame(width: 15, height: 15)
                                if criterion.colorValue == c {
                                    Circle().strokeBorder(.white, lineWidth: 2).frame(width: 18, height: 18)
                                }
                            }
                        }.buttonStyle(.plain).help(c.title)
                    }
                }
                Spacer()

            case .size:
                Picker("Size", selection: $criterion.sizeComparator) {
                    ForEach(SizeComparator.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().frame(width: 125)
                TextField("100", text: $criterion.sizeAmount)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 85)
                    .onSubmit(onSubmit)
                Picker("Unit", selection: $criterion.sizeUnit) {
                    ForEach(SizeUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().frame(width: 68)
                Spacer()

            case .modified, .created, .opened:
                Text("is").font(.caption).foregroundStyle(.secondary)
                Picker("Range", selection: $criterion.datePreset) {
                    ForEach(DateRangePreset.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().frame(width: 135)
                if criterion.datePreset == .after || criterion.datePreset == .before {
                    DatePicker("Date", selection: $criterion.dateValue, displayedComponents: .date)
                        .labelsHidden()
                }
                Spacer()
            }

            HStack(spacing: 4) {
                Button(action: onRemove) { Image(systemName: "minus.circle") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).disabled(!canRemove)
                Button(action: onAdd) { Image(systemName: "plus.circle") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
    }
}
