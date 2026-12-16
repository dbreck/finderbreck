import Foundation
import os
import FinderBreckCore

/// One row in a folder. Built off the main thread by `FolderLoader`.
struct BrowserItem: Identifiable, Equatable, Sendable {
    var id: URL { url }
    let url: URL
    /// Stored, because deriving it from the URL dominated sorting in large folders.
    let name: String
    /// A directory on disk, or a link to one. Also true for packages such as `.app`.
    let directory: Bool
    /// A directory the system presents as a single file.
    let package: Bool
    let link: Bool
    /// A link whose original can't be found.
    let brokenLink: Bool
    let size: Int64
    let modified: Date
    let created: Date
    let added: Date
    let kind: String
    let tagColors: [FileTags.Color]
    let tagNames: [String]
    /// Permission bits, zero when unknown.
    let mode: UInt16
    /// A folder or package that brings its own icon.
    let customIcon: Bool
    /// Lives in Dropbox, Drive or iCloud and hasn't been downloaded. Reading it downloads it.
    let onlineOnly: Bool
    /// Lowercased filename extension. Empty for folders.
    let ext: String

    init(url: URL, directory: Bool, package: Bool = false, link: Bool, brokenLink: Bool = false, size: Int64,
         modified: Date, created: Date = .distantPast, added: Date = .distantPast, kind: String, tagColors: [FileTags.Color] = [],
         tagNames: [String] = [], mode: UInt16 = 0, customIcon: Bool = false, onlineOnly: Bool = false) {
        self.url = url; name = url.lastPathComponent
        self.directory = directory; self.package = package; self.link = link; self.brokenLink = brokenLink
        self.size = size; self.modified = modified; self.created = created; self.added = added
        self.kind = kind; self.tagColors = tagColors; self.tagNames = tagNames; self.mode = mode; self.customIcon = customIcon; self.onlineOnly = onlineOnly
        ext = directory && !package ? "" : (name as NSString).pathExtension.lowercased()
    }

    /// Opens inside the browser. Packages open in their app instead.
    var browsable: Bool { directory && !package }
    var hidden: Bool { name.hasPrefix(".") }
    var sizeLabel: String { directory ? "—" : ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }
}

enum BrowserSort: String, CaseIterable, Codable, Sendable {
    case name = "Name", modified = "Modified", created = "Created", added = "Date Added", size = "Size", kind = "Kind", ext = "Extension"
}
enum BrowserViewMode: String, CaseIterable, Codable, Sendable { case list = "List", icons = "Icons", columns = "Columns" }

struct BrowserOrder: Equatable, Sendable {
    var sort: BrowserSort = .name
    var ascending = true
    var foldersFirst = true

    func sorted(_ items: [BrowserItem]) -> [BrowserItem] { items.sorted(by: precedes) }

    func precedes(_ a: BrowserItem, _ b: BrowserItem) -> Bool {
        if foldersFirst && a.browsable != b.browsable { return a.browsable }
        var comparison: ComparisonResult
        switch sort {
        case .name: comparison = .orderedSame
        case .modified: comparison = compare(a.modified, b.modified)
        case .created: comparison = compare(a.created, b.created)
        case .added: comparison = compare(a.added, b.added)
        case .size: comparison = compare(a.size, b.size)
        case .kind: comparison = a.kind == b.kind ? .orderedSame : a.kind.localizedStandardCompare(b.kind)
        case .ext: comparison = a.ext == b.ext ? .orderedSame : a.ext.localizedStandardCompare(b.ext)
        }
        // Ties fall back to the name, then to exact bytes, so descending is always the exact reverse
        // even when localized names compare equal (case or Unicode equivalents).
        if comparison == .orderedSame { comparison = a.name.localizedStandardCompare(b.name) }
        if comparison == .orderedSame { comparison = compare(a.name, b.name) }
        if comparison == .orderedSame { comparison = compare(a.url.path, b.url.path) }
        return comparison == (ascending ? .orderedAscending : .orderedDescending)
    }
    private func compare<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
        a == b ? .orderedSame : a < b ? .orderedAscending : .orderedDescending
    }
}

/// The folder filter. Plain text matches anywhere in the name; `*` and `?` match whole names, as in a shell.
struct NameFilter: Sendable {
    let text: String
    private let glob: Bool
    init(_ text: String) { self.text = text; glob = text.contains("*") || text.contains("?") }
    func matches(_ item: BrowserItem) -> Bool {
        text.isEmpty || (glob ? fnmatch(text, item.name, FNM_CASEFOLD) == 0 : item.name.localizedStandardContains(text))
    }
}

/// Why a folder has nothing to show, in words that say what to do next.
struct FolderProblem: Equatable, Sendable {
    var message: String
    /// macOS privacy settings are blocking access, so trying again won't help on its own.
    var needsAccess = false

    init(_ error: Error, folder: URL) {
        let name = folder.path == "/" ? "this disk" : "“\(folder.lastPathComponent)”"
        let cocoa = error as NSError
        let posix = cocoa.domain == NSPOSIXErrorDomain ? cocoa.code : (cocoa.userInfo[NSUnderlyingErrorKey] as? NSError)?.code
        if error is DirectoryListingError {
            message = error.localizedDescription
        } else if cocoa.code == NSFileReadNoSuchFileError || posix == Int(ENOENT) {
            message = "\(name) isn’t here any more. It may have been moved, renamed or deleted, or its drive may be disconnected."
        } else if cocoa.code == NSFileReadNoPermissionError || posix == Int(EACCES) || posix == Int(EPERM) {
            message = "macOS isn’t letting FinderBreck read \(name)."
            needsAccess = posix == Int(EPERM)
        } else if posix == Int(ENOTDIR) {
            message = "\(name) is a file, not a folder."
        } else {
            message = error.localizedDescription
        }
    }
}

struct FolderContents: Sendable {
    var items: [BrowserItem]
    /// Where the folder really is, when the path on screen passes through a link.
    var realLocation: URL?
}

enum FolderLoader {
    private static let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .fileSizeKey,
        .contentModificationDateKey, .creationDateKey, .addedToDirectoryDateKey]

    static func contents(of directory: URL, includeHidden: Bool, order: BrowserOrder) throws -> FolderContents {
        let children = try DirectoryListing.children(of: directory, includeHidden: includeHidden, keys: keys)
        let keySet = Set(keys), namesVolumes = directory.path == "/Volumes"
        // Tags cost one system call per file, so big folders are split across cores.
        let items = concurrentMap(children) { item(for: $0, keys: keySet, sharedKind: !namesVolumes) }.compactMap { $0 }
        let real = DirectoryListing.resolved(directory)
        return FolderContents(items: order.sorted(items), realLocation: real?.path == directory.path ? nil : real)
    }

    private static func item(for child: DirectoryListing.Child, keys: Set<URLResourceKey>, sharedKind: Bool) -> BrowserItem? {
        var info = stat()
        let known = lstat(child.source.path, &info) == 0
        guard let values = try? child.source.resourceValues(forKeys: keys) else {
            // One unreadable entry must not hide the rest of the folder.
            guard known else { return nil }
            return BrowserItem(url: child.url, directory: info.st_mode & S_IFMT == S_IFDIR, link: info.st_mode & S_IFMT == S_IFLNK,
                size: Int64(info.st_size), modified: Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)), kind: "Unreadable")
        }
        let link = values.isSymbolicLink == true
        var directory = values.isDirectory == true, package = values.isPackage == true, broken = false
        if link {
            if let target = DirectoryListing.resolved(child.source) {
                let original = try? target.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                directory = original?.isDirectory == true; package = original?.isPackage == true
            } else { broken = true }
        }
        let tags = FileTags.summary(at: child.source)
        return BrowserItem(url: child.url, directory: directory, package: package, link: link, brokenLink: broken,
            size: Int64(values.fileSize ?? 0), modified: values.contentModificationDate ?? .distantPast,
            created: values.creationDate ?? .distantPast, added: values.addedToDirectoryDate ?? .distantPast,
            kind: kind(of: child.source, directory: directory, package: package, link: link, shared: sharedKind),
            tagColors: tags.colors, tagNames: tags.names, mode: known ? info.st_mode & 0o7777 : 0,
            customIcon: directory && (package || FileFacts.hasCustomIcon(child.source)),
            onlineOnly: known && !directory && info.st_flags & UInt32(SF_DATALESS) != 0)
    }

    private static let kinds = OSAllocatedUnfairLock(initialState: [String: String]())
    /// Launch Services takes longer to describe a file than everything else here combined, and the answer
    /// depends only on the extension.
    private static func kind(of url: URL, directory: Bool, package: Bool, link: Bool, shared: Bool) -> String {
        let ext = url.pathExtension.lowercased()
        let key: String? = !shared ? nil : link ? "/link" : directory && !package ? "/folder" : ext.isEmpty ? nil : (package ? "/package." : ".") + ext
        if let key, let known = kinds.withLock({ $0[key] }) { return known }
        let value = (try? url.resourceValues(forKeys: [.localizedTypeDescriptionKey]))?.localizedTypeDescription ?? "File"
        if let key { kinds.withLock { $0[key] = value } }
        return value
    }

    private static func concurrentMap<T: Sendable, R: Sendable>(_ input: [T], _ transform: @Sendable (T) -> R) -> [R] {
        let chunk = 64
        guard input.count > chunk else { return input.map(transform) }
        var results = [R?](repeating: nil, count: input.count)
        results.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let slots = buffer
            DispatchQueue.concurrentPerform(iterations: (input.count + chunk - 1) / chunk) { part in
                for index in part * chunk ..< min(input.count, (part + 1) * chunk) { slots[index] = transform(input[index]) }
            }
        }
        return results.map { $0! }
    }
}
