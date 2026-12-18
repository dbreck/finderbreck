import Foundation
import AppKit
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
    let lastOpened: Date
    let kind: String
    let tagColors: [FileTags.Color]
    let tagNames: [String]
    /// Permission bits, zero when unknown.
    let mode: UInt16
    /// POSIX owner/group IDs from lstat.
    let uid: UInt32
    let gid: UInt32
    /// A folder or package that brings its own icon.
    let customIcon: Bool
    /// Lives in Dropbox, Drive or iCloud and hasn't been downloaded. Reading it downloads it.
    let onlineOnly: Bool
    /// Lowercased filename extension. Empty for folders.
    let ext: String

    init(url: URL, directory: Bool, package: Bool = false, link: Bool, brokenLink: Bool = false, size: Int64,
         modified: Date, created: Date = .distantPast, added: Date = .distantPast, lastOpened: Date = .distantPast,
         kind: String, tagColors: [FileTags.Color] = [], tagNames: [String] = [],
         mode: UInt16 = 0, uid: UInt32 = 0, gid: UInt32 = 0, customIcon: Bool = false, onlineOnly: Bool = false) {
        self.url = url; name = url.lastPathComponent
        self.directory = directory; self.package = package; self.link = link; self.brokenLink = brokenLink
        self.size = size; self.modified = modified; self.created = created; self.added = added; self.lastOpened = lastOpened
        self.kind = kind; self.tagColors = tagColors; self.tagNames = tagNames
        self.mode = mode; self.uid = uid; self.gid = gid; self.customIcon = customIcon; self.onlineOnly = onlineOnly
        ext = directory && !package ? "" : (name as NSString).pathExtension.lowercased()
    }

    /// Opens inside the browser. Packages open in their app instead.
    var browsable: Bool { directory && !package }
    var hidden: Bool { name.hasPrefix(".") }
    var sizeLabel: String { directory ? "—" : ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }
    var parentName: String {
        let parent = url.deletingLastPathComponent().lastPathComponent
        return parent.isEmpty ? "/" : parent
    }
    var displayPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let raw = url.path
        if raw == home { return "~" }
        if raw.hasPrefix(home + "/") { return "~" + raw.dropFirst(home.count) }
        return raw
    }
    var accessLabel: String {
        guard mode != 0 else { return "—" }
        let chars: [Character] = ["r", "w", "x"]
        var perm = ""
        for shift in [6, 3, 0] {
            let triad = (mode >> shift) & 0o7
            for bit in 0..<3 { perm.append((triad & (4 >> bit)) != 0 ? chars[bit] : "-") }
        }
        return perm
    }
    var labelName: String {
        guard let first = tagColors.first(where: { $0 != .none }) else { return "" }
        return first.title
    }
}

/// Cached on-demand metadata lookups for extended List View columns and sorting.
enum BrowserItemMetadata {
    private static let owners = OSAllocatedUnfairLock(initialState: [UInt32: String]())
    private static let groups = OSAllocatedUnfairLock(initialState: [UInt32: String]())
    private static let apps = OSAllocatedUnfairLock(initialState: [String: String]())
    private static let commentsCache = OSAllocatedUnfairLock(initialState: [String: String]())
    private static let ratingsCache = OSAllocatedUnfairLock(initialState: [String: Double]())
    private static let versionsCache = OSAllocatedUnfairLock(initialState: [String: String]())
    private static let infoCache = OSAllocatedUnfairLock(initialState: [String: String]())

    static func ownerName(for uid: UInt32) -> String {
        if let known = owners.withLock({ $0[uid] }) { return known }
        let name = getpwuid(uid).map { String(cString: $0.pointee.pw_name) } ?? "\(uid)"
        owners.withLock { $0[uid] = name }
        return name
    }

    static func groupName(for gid: UInt32) -> String {
        if let known = groups.withLock({ $0[gid] }) { return known }
        let name = getgrgid(gid).map { String(cString: $0.pointee.gr_name) } ?? "\(gid)"
        groups.withLock { $0[gid] = name }
        return name
    }

    static func defaultApplication(for item: BrowserItem) -> String {
        if item.browsable { return "FinderBreck" }
        let cacheKey = item.package ? "pkg:" + item.url.path : (item.ext.isEmpty ? "file:" + item.url.path : "." + item.ext)
        if let known = apps.withLock({ $0[cacheKey] }) { return known }
        let appName: String
        if let appURL = NSWorkspace.shared.urlForApplication(toOpen: item.url) {
            appName = appURL.deletingPathExtension().lastPathComponent
        } else {
            appName = ""
        }
        apps.withLock {
            if $0.count > 2048 { $0.removeAll(keepingCapacity: true) }
            $0[cacheKey] = appName
        }
        return appName
    }

    private static func fileCacheKey(_ item: BrowserItem) -> String {
        "\(item.url.path)|\(item.modified.timeIntervalSince1970)|\(item.size)"
    }

    private static func readPlistXattr(_ name: String, at path: String) -> Any? {
        let length = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard length > 0, length <= 1_048_576 else { return nil }
        var data = Data(count: length)
        let read = data.withUnsafeMutableBytes { buf in
            getxattr(path, name, buf.baseAddress, length, 0, XATTR_NOFOLLOW)
        }
        guard read == length else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
    }

    static func finderComment(for item: BrowserItem) -> String {
        let key = fileCacheKey(item)
        if let known = commentsCache.withLock({ $0[key] }) { return known }
        let raw = (readPlistXattr("com.apple.metadata:kMDItemFinderComment", at: item.url.path) as? String) ?? ""
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        commentsCache.withLock {
            if $0.count > 4096 { $0.removeAll(keepingCapacity: true) }
            $0[key] = trimmed
        }
        return trimmed
    }

    static func ratingValue(for item: BrowserItem) -> Double {
        let key = fileCacheKey(item)
        if let known = ratingsCache.withLock({ $0[key] }) { return known }
        let raw = readPlistXattr("com.apple.metadata:kMDItemStarRating", at: item.url.path)
        let score = (raw as? NSNumber)?.doubleValue ?? 0
        ratingsCache.withLock {
            if $0.count > 4096 { $0.removeAll(keepingCapacity: true) }
            $0[key] = score
        }
        return score
    }

    static func ratingLabel(for item: BrowserItem) -> String {
        let score = ratingValue(for: item)
        guard score > 0 else { return "" }
        let filled = min(5, max(1, Int(score.rounded())))
        return String(repeating: "★", count: filled) + String(repeating: "☆", count: 5 - filled)
    }

    static func versionString(for item: BrowserItem) -> String {
        let key = fileCacheKey(item)
        if let known = versionsCache.withLock({ $0[key] }) { return known }
        var version = ""
        if item.package {
            let plistURL = item.url.appendingPathComponent("Contents/Info.plist")
            if let dict = NSDictionary(contentsOf: plistURL) {
                version = (dict["CFBundleShortVersionString"] as? String)
                    ?? (dict["CFBundleVersion"] as? String)
                    ?? ""
            }
        }
        if version.isEmpty, let xattr = readPlistXattr("com.apple.metadata:kMDItemVersion", at: item.url.path) as? String {
            version = xattr
        }
        let resolved = version
        versionsCache.withLock {
            if $0.count > 4096 { $0.removeAll(keepingCapacity: true) }
            $0[key] = resolved
        }
        return resolved
    }

    static func infoSummary(for item: BrowserItem) -> String {
        let key = fileCacheKey(item)
        if let known = infoCache.withLock({ $0[key] }) { return known }
        let value: String
        if item.browsable {
            value = folderItemCountLabel(at: item.url)
        } else if item.package {
            let ver = versionString(for: item)
            value = ver.isEmpty ? item.kind : "v\(ver)"
        } else if !item.onlineOnly, FileFacts.rasterExtensions.contains(item.ext) {
            if let source = CGImageSourceCreateWithURL(item.url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
               let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
               let w = facts[kCGImagePropertyPixelWidth] as? Int, let h = facts[kCGImagePropertyPixelHeight] as? Int {
                let sideways = (facts[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
                value = sideways ? "\(h) × \(w)" : "\(w) × \(h)"
            } else {
                value = ""
            }
        } else {
            value = ""
        }
        infoCache.withLock {
            if $0.count > 4096 { $0.removeAll(keepingCapacity: true) }
            $0[key] = value
        }
        return value
    }

    private static func folderItemCountLabel(at url: URL) -> String {
        guard let dir = opendir(url.path) else { return "" }
        defer { closedir(dir) }
        var count = 0
        while let entry = readdir(dir) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN)) { String(cString: $0) }
            }
            if name == "." || name == ".." || name.hasPrefix(".") { continue }
            count += 1
        }
        return count == 1 ? "1 item" : "\(count) items"
    }
}

enum BrowserSort: String, CaseIterable, Codable, Sendable {
    case name = "Name"
    case modified = "Modified"
    case created = "Created"
    case added = "Date Added"
    case lastOpened = "Date Last Opened"
    case size = "Size"
    case kind = "Kind"
    case ext = "Extension"
    case access = "Access"
    case application = "Application"
    case comments = "Comments"
    case group = "Group"
    case info = "Info"
    case label = "Label"
    case owner = "Owner"
    case parent = "Parent"
    case path = "Path"
    case rating = "Rating"
    case tags = "Tags"
    case version = "Version"

    /// Path Finder–style display name for menus.
    var menuTitle: String {
        switch self {
        case .modified: return "Date Modified"
        case .created: return "Date Created"
        default: return rawValue
        }
    }

    /// Standard primary sorts shown in compact menus, plus full alphabetical list for the column header menu.
    static let primary: [BrowserSort] = [.name, .modified, .created, .added, .lastOpened, .size, .kind, .ext]
    static let alphabetical: [BrowserSort] = allCases.sorted { $0.menuTitle.localizedCaseInsensitiveCompare($1.menuTitle) == .orderedAscending }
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
        case .lastOpened: comparison = compare(a.lastOpened, b.lastOpened)
        case .size: comparison = compare(a.size, b.size)
        case .kind: comparison = compareText(a.kind, b.kind)
        case .ext: comparison = compareText(a.ext, b.ext)
        case .access: comparison = compare(a.mode, b.mode)
        case .application: comparison = compareText(BrowserItemMetadata.defaultApplication(for: a), BrowserItemMetadata.defaultApplication(for: b))
        case .comments: comparison = compareText(BrowserItemMetadata.finderComment(for: a), BrowserItemMetadata.finderComment(for: b))
        case .group: comparison = compareText(BrowserItemMetadata.groupName(for: a.gid), BrowserItemMetadata.groupName(for: b.gid))
        case .info: comparison = compareText(BrowserItemMetadata.infoSummary(for: a), BrowserItemMetadata.infoSummary(for: b))
        case .label: comparison = compareText(a.labelName, b.labelName)
        case .owner: comparison = compareText(BrowserItemMetadata.ownerName(for: a.uid), BrowserItemMetadata.ownerName(for: b.uid))
        case .parent: comparison = compareText(a.parentName, b.parentName)
        case .path: comparison = compareText(a.url.path, b.url.path)
        case .rating: comparison = compare(BrowserItemMetadata.ratingValue(for: a), BrowserItemMetadata.ratingValue(for: b))
        case .tags: comparison = compareText(a.tagNames.joined(separator: ", "), b.tagNames.joined(separator: ", "))
        case .version: comparison = compareText(BrowserItemMetadata.versionString(for: a), BrowserItemMetadata.versionString(for: b))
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
    private func compareText(_ a: String, _ b: String) -> ComparisonResult {
        a == b ? .orderedSame : a.localizedStandardCompare(b)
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
        .contentModificationDateKey, .creationDateKey, .addedToDirectoryDateKey, .contentAccessDateKey]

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
            lastOpened: values.contentAccessDate ?? .distantPast,
            kind: kind(of: child.source, directory: directory, package: package, link: link, shared: sharedKind),
            tagColors: tags.colors, tagNames: tags.names, mode: known ? info.st_mode & 0o7777 : 0,
            uid: known ? info.st_uid : 0, gid: known ? info.st_gid : 0,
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
