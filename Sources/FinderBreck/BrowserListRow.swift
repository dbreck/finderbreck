import Foundation

struct BrowserListGroup: Equatable {
    let kind: String
    let title: String
    let count: Int
    let isFolder: Bool
    let symbol: String
}

struct BrowserListRow {
    let group: BrowserListGroup?
    let item: BrowserItem?
    /// Nesting depth in List View (0 for top-level items, 1+ for expanded folder children).
    let depth: Int
    /// True when `item` is a folder currently twirled open in List View.
    let isExpanded: Bool
    /// True while an expanded folder is loading its children off the main thread.
    let isLoadingChildren: Bool

    init(group: BrowserListGroup?, item: BrowserItem?, depth: Int = 0, isExpanded: Bool = false, isLoadingChildren: Bool = false) {
        self.group = group
        self.item = item
        self.depth = depth
        self.isExpanded = isExpanded
        self.isLoadingChildren = isLoadingChildren
    }

    var heading: String? {
        group.map { "\($0.title) · \($0.count)" }
    }

    static func make(
        _ items: [BrowserItem],
        grouped: Bool,
        foldersFirst: Bool,
        expanded: Set<URL> = [],
        children: [URL: [BrowserItem]] = [:],
        loading: Set<URL> = []
    ) -> [BrowserListRow] {
        var result: [BrowserListRow] = []
        result.reserveCapacity(items.count + (grouped ? 8 : 0))

        func appendItem(_ item: BrowserItem, depth: Int, ancestors: Set<String>) {
            let open = item.browsable && expanded.contains(item.url)
            result.append(BrowserListRow(
                group: nil,
                item: item,
                depth: depth,
                isExpanded: open,
                isLoadingChildren: open && loading.contains(item.url)
            ))
            guard open, depth < 16 else { return }
            let canonical = item.url.resolvingSymlinksInPath().path
            guard !ancestors.contains(canonical) else { return }
            let nextAncestors = ancestors.union([canonical])
            for child in children[item.url] ?? [] {
                appendItem(child, depth: depth + 1, ancestors: nextAncestors)
            }
        }

        if !grouped {
            for item in items { appendItem(item, depth: 0, ancestors: []) }
            return result
        }

        let groups = Dictionary(grouping: items, by: \.kind)
        let keys = groups.keys.sorted { a, b in
            if foldersFirst {
                let aFolder = groups[a]!.allSatisfy(\.browsable), bFolder = groups[b]!.allSatisfy(\.browsable)
                if aFolder != bFolder { return aFolder }
            }
            let comparison = a.localizedStandardCompare(b)
            return comparison == .orderedSame ? a < b : comparison == .orderedAscending
        }
        for key in keys {
            let members = groups[key]!
            let isFolder = members.allSatisfy(\.browsable)
            let group = BrowserListGroup(
                kind: key,
                title: pluralized(key, count: members.count),
                count: members.count,
                isFolder: isFolder,
                symbol: symbol(for: key, isFolder: isFolder)
            )
            result.append(BrowserListRow(group: group, item: nil))
            for member in members { appendItem(member, depth: 0, ancestors: []) }
        }
        return result
    }

    /// Pluralizes countable macOS kind names ("Folder" -> "Folders", "PNG image" -> "PNG images", "Alias" -> "Aliases")
    /// while leaving mass nouns and formats ("Text", "Swift Source", "HTML text", "After Effects JSON") intact.
    static func pluralized(_ kind: String, count: Int) -> String {
        guard count != 1, !kind.isEmpty else { return kind }
        let parts = kind.split(separator: " ", omittingEmptySubsequences: false)
        guard let last = parts.last else { return kind }
        let lastWord = String(last)
        guard let pluralLower = countableKindPlurals[lastWord.lowercased()] else { return kind }
        let adjusted: String
        if lastWord == lastWord.uppercased(), lastWord.count > 1 {
            adjusted = pluralLower.uppercased()
        } else if let first = lastWord.first, first.isUppercase {
            adjusted = pluralLower.prefix(1).uppercased() + pluralLower.dropFirst()
        } else {
            adjusted = pluralLower
        }
        if parts.count == 1 { return adjusted }
        return parts.dropLast().joined(separator: " ") + " " + adjusted
    }

    static func symbol(for kind: String, isFolder: Bool) -> String {
        if isFolder { return "folder.fill" }
        let lower = kind.lowercased()
        if lower.contains("alias") || lower.contains("link") { return "link" }
        if lower.contains("application") || lower == "app" { return "app.fill" }
        if lower.contains("disk image") { return "opticaldiscdrive.fill" }
        if lower.contains("image") || lower.contains("photo") || lower.contains("icon") || lower.contains("drawing") || lower.contains("illustration") { return "photo.fill" }
        if lower.contains("movie") || lower.contains("video") || lower.contains("quicktime") || lower.contains("mpeg") { return "film" }
        if lower.contains("audio") || lower.contains("music") || lower.contains("sound") || lower.contains("mp3") || lower.contains("wav") { return "music.note" }
        if lower.contains("archive") || lower.contains("zip") || lower.contains("tar") || lower.contains("gzip") { return "archivebox.fill" }
        if lower.contains("font") { return "textformat" }
        if lower.contains("spreadsheet") || lower.contains("excel") || lower.contains("csv") { return "tablecells" }
        if lower.contains("source") || lower.contains("script") || lower.contains("json") || lower.contains("html") || lower.contains("css") || lower.contains("xml") || lower.contains("property list") || lower.contains("executable") { return "chevron.left.forwardslash.chevron.right" }
        if lower.contains("pdf") || lower.contains("document") || lower.contains("text") || lower.contains("markdown") || lower.contains("log") { return "doc.text.fill" }
        return "doc.fill"
    }

    private static let countableKindPlurals: [String: String] = [
        "folder": "folders",
        "file": "files",
        "document": "documents",
        "image": "images",
        "application": "applications",
        "app": "apps",
        "alias": "aliases",
        "link": "links",
        "archive": "archives",
        "script": "scripts",
        "list": "lists",
        "volume": "volumes",
        "package": "packages",
        "bundle": "bundles",
        "plugin": "plugins",
        "plug-in": "plug-ins",
        "movie": "movies",
        "video": "videos",
        "clip": "clips",
        "recording": "recordings",
        "font": "fonts",
        "spreadsheet": "spreadsheets",
        "presentation": "presentations",
        "drawing": "drawings",
        "illustration": "illustrations",
        "icon": "icons",
        "shortcut": "shortcuts",
        "bookmark": "bookmarks",
        "certificate": "certificates",
        "profile": "profiles",
        "library": "libraries",
        "framework": "frameworks",
        "sheet": "sheets",
        "page": "pages",
        "note": "notes",
        "database": "databases",
        "table": "tables",
        "template": "templates",
        "theme": "themes",
        "project": "projects",
        "workspace": "workspaces",
        "message": "messages",
        "contact": "contacts",
        "event": "events",
        "calendar": "calendars",
        "book": "books",
        "disk": "disks",
        "drive": "drives",
        "stylesheet": "stylesheets",
        "module": "modules",
        "component": "components",
        "patch": "patches",
        "diff": "diffs",
        "backup": "backups",
        "snapshot": "snapshots",
        "installer": "installers",
        "executable": "executables",
        "binary": "binaries",
        "program": "programs",
        "tool": "tools",
        "widget": "widgets",
        "item": "items"
    ]
}
