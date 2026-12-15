import SwiftUI
import AppKit
import FinderBreckCore

struct PaletteEntry: Identifiable {
    let id = UUID()
    let title: String
    let subtitle: String
    let category: String
    let icon: String
    let url: URL?
    let action: () -> Void
}

struct CommandPaletteSheet: View {
    let workspace: Workspace
    let favoritesStore: FavoritesStore
    let onCommand: (PaletteCommand) -> Void
    @Environment(\.dismiss) private var dismiss
    @Bindable private var theme = AppTheme.shared
    @State private var query = ""
    @State private var selectedIndex = 0
    @FocusState private var fieldFocused: Bool

    enum PaletteCommand {
        case findFiles
        case compareFolders
        case gitStatus
        case convertImages
        case batchRename
        case folderSize
        case duplicates
        case manageTrash
        case pinCurrentFolder
        case newGroup
        case importPathFinder
        case processes
        case tabSets
    }

    private var allEntries: [PaletteEntry] {
        var list: [PaletteEntry] = []

        // Favorites
        for fav in favoritesStore.allFolderFavorites {
            guard let path = fav.path else { continue }
            let url = URL(fileURLWithPath: path)
            list.append(PaletteEntry(
                title: fav.name,
                subtitle: PathFormatter.format(url, as: .tilde),
                category: "Favorite",
                icon: "star.fill",
                url: url
            ) { workspace.active.tab.navigate(url) })
        }

        // Recent folders
        for url in workspace.recentFolders {
            list.append(PaletteEntry(
                title: url.lastPathComponent,
                subtitle: PathFormatter.format(url, as: .tilde),
                category: "Recent",
                icon: "clock",
                url: url
            ) { workspace.active.tab.navigate(url) })
        }

        // Subfolders of active directory
        for item in workspace.active.tab.items where item.directory {
            list.append(PaletteEntry(
                title: item.name,
                subtitle: "In " + workspace.active.tab.url.lastPathComponent,
                category: "Folder",
                icon: "folder.fill",
                url: item.url
            ) { workspace.active.tab.navigate(item.url) })
        }

        // Actions
        let actions: [(String, String, String, () -> Void)] = [
            ("Switch to Columns View", "⌘3", "rectangle.split.3x1", { workspace.active.tab.viewMode = .columns }),
            ("Switch to List View", "⌘2", "list.bullet", { workspace.active.tab.viewMode = .list }),
            ("Switch to Icons View", "⌘1", "square.grid.2x2", { workspace.active.tab.viewMode = .icons }),
            ("Toggle Dual Pane", "⇧⌘D", "rectangle.split.2x1", { workspace.dual.toggle() }),
            ("Stack Panes Vertically / Horizontally", "Split orientation", "rectangle.split.1x2", { workspace.stackedPanes.toggle() }),
            ("Toggle Embedded Terminal Shelf", "⌥⌘J", "terminal", { workspace.shellVisible.toggle() }),
            ("Toggle Inspector", "⌥⌘I", "sidebar.right", { workspace.inspector.toggle() }),
            ("Toggle Hidden Files", "⇧⌘.", "eye.slash", { workspace.active.tab.showHidden.toggle(); workspace.active.tab.reload() }),
            ("Find Files…", "⌘F", "magnifyingglass", { onCommand(.findFiles) }),
            ("Copy Path — POSIX", "Full path", "doc.on.doc", { workspace.copyPaths(as: .posix) }),
            ("Copy Path — Shell Escaped", "Terminal safe", "terminal", { workspace.copyPaths(as: .shellEscaped) }),
            ("Copy Path — Tilde (~/)", "Short home path", "doc.on.doc", { workspace.copyPaths(as: .tilde) }),
            ("Copy Path — Relative to Project", "Project-relative", "folder.badge.gearshape", { workspace.copyPaths(as: .relative) }),
            ("Copy Path — Markdown Link", "Markdown image/link", "text.document", { workspace.copyPaths(as: .markdownLink) }),
            ("Copy Path — HTML Snippet", "<img> / <link> / <script>", "chevron.left.forwardslash.chevron.right", { workspace.copyPaths(as: .htmlSnippet) }),
            ("Git Status & Diff…", "Stage, unstage, diff", "arrow.triangle.branch", { onCommand(.gitStatus) }),
            ("Compare / Sync Panes…", "FolderSync & merge", "arrow.left.arrow.right", { onCommand(.compareFolders) }),
            ("Optimize / Convert Images…", "WebP, AVIF, PNG, JPEG", "photo.on.rectangle", { onCommand(.convertImages) }),
            ("Batch Rename Selection…", "Regex, slugify, numbering", "pencil.and.list.clipboard", { onCommand(.batchRename) }),
            ("Folder Size Browser…", "Logical & allocated sizes", "chart.bar", { onCommand(.folderSize) }),
            ("Find Duplicate Files…", "SHA-256 duplicate scan", "doc.on.doc.fill", { onCommand(.duplicates) }),
            ("Manage / Empty Trash…", "Browse or empty ~/.Trash", "trash", { onCommand(.manageTrash) }),
            ("Pin Current Folder to Favorites…", "Custom icon, label & group", "pin", { onCommand(.pinCurrentFolder) }),
            ("New Collapsible Sidebar Group…", "Organize favorites", "folder.badge.plus", { onCommand(.newGroup) }),
            ("Import Path Finder Sidebar", "Bring over all PF pins & logos", "square.and.arrow.down", { onCommand(.importPathFinder) }),
            ("Tab Sets / Presets…", "Save & restore layouts", "rectangle.stack", { onCommand(.tabSets) }),
            ("Process Viewer…", "Running macOS processes", "cpu", { onCommand(.processes) }),
            ("Delete Selection Immediately…", "⌥⌘⌫ Permanent delete", "trash.slash", { workspace.deleteSelectionPermanently() })
        ]
        for (title, sub, icon, fn) in actions {
            list.append(PaletteEntry(title: title, subtitle: sub, category: "Action", icon: icon, url: nil, action: fn))
        }

        // Open in installed editors
        for editor in DevAppLauncher.installedEditors() {
            list.append(PaletteEntry(
                title: "Open Current Folder in \(editor.name)",
                subtitle: workspace.active.tab.url.lastPathComponent,
                category: "Launch",
                icon: editor.symbol,
                url: nil
            ) { DevAppLauncher.open(workspace.active.tab.url, in: editor) })
        }

        return list
    }

    private var filtered: [PaletteEntry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return Array(allEntries.prefix(30)) }
        let scored: [(PaletteEntry, Int)] = allEntries.compactMap { entry in
            if entry.title.localizedCaseInsensitiveContains(q) {
                let starts = entry.title.lowercased().hasPrefix(q.lowercased()) ? 100 : 60
                return (entry, starts)
            }
            if entry.subtitle.localizedCaseInsensitiveContains(q) || entry.category.localizedCaseInsensitiveContains(q) {
                return (entry, 30)
            }
            if fuzzyMatch(q.lowercased(), in: entry.title.lowercased()) {
                return (entry, 20)
            }
            return nil
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(25).map(\.0)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16))
                    .foregroundStyle(theme.accentColor)
                TextField("Jump to favorite, folder, or run command…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16))
                    .focused($fieldFocused)
                    .onSubmit { runSelected() }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
                }
                Text("⌘K").font(.caption2.monospaced()).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.quaternary, in: .rect(cornerRadius: 4)).foregroundStyle(.secondary)
            }
            .padding(14)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(filtered.enumerated()), id: \.element.id) { idx, entry in
                            let isSelected = idx == selectedIndex
                            Button {
                                entry.action()
                                dismiss()
                            } label: {
                                HStack(spacing: 10) {
                                    if let url = entry.url {
                                        FileIcon(url: url, size: 18, isDirectory: true)
                                    } else {
                                        Image(systemName: entry.icon)
                                            .font(.system(size: 13))
                                            .foregroundStyle(isSelected ? .white : theme.accentColor)
                                            .frame(width: 18)
                                    }
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(entry.title)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(isSelected ? .white : .primary)
                                            .lineLimit(1)
                                        Text(entry.subtitle)
                                            .font(.system(size: 11))
                                            .foregroundStyle(isSelected ? .white.opacity(0.8) : .secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer()
                                    Text(entry.category)
                                        .font(.system(size: 10, weight: .medium))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(isSelected ? Color.white.opacity(0.2) : Color.primary.opacity(0.07), in: .rect(cornerRadius: 4))
                                        .foregroundStyle(isSelected ? .white : .secondary)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(isSelected ? theme.accentColor : .clear, in: .rect(cornerRadius: 7))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(idx)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: selectedIndex) {
                    proxy.scrollTo(selectedIndex)
                }
            }
            .frame(height: 360)

            Divider()

            HStack {
                Text("↑↓ Navigate · ↵ Run · Esc Close")
                    .font(.caption2).foregroundStyle(.tertiary)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.bar)
        }
        .frame(width: 600)
        .onAppear { fieldFocused = true; selectedIndex = 0 }
        .onChange(of: query) { selectedIndex = 0 }
        .onKeyPress(.downArrow) {
            if !filtered.isEmpty { selectedIndex = min(filtered.count - 1, selectedIndex + 1) }
            return .handled
        }
        .onKeyPress(.upArrow) {
            selectedIndex = max(0, selectedIndex - 1)
            return .handled
        }
    }

    private func runSelected() {
        let items = filtered
        guard items.indices.contains(selectedIndex) else { return }
        items[selectedIndex].action()
        dismiss()
    }

    private func fuzzyMatch(_ needle: String, in haystack: String) -> Bool {
        var idx = haystack.startIndex
        for ch in needle {
            guard let found = haystack[idx...].firstIndex(of: ch) else { return false }
            idx = haystack.index(after: found)
        }
        return true
    }
}
