import Foundation
import Darwin

public enum SearchKind: String, CaseIterable, Codable, Sendable {
    case any = "Any"
    case file = "Files"
    case directory = "Folders"
    case link = "Symbolic links"
    case image = "Images"
    case video = "Videos"
    case audio = "Audio"
    case pdf = "PDF"
    case code = "Code"
    case text = "Text"
    case archive = "Archives"
    case font = "Fonts"
    case application = "Applications"
}

public enum TextMatchMode: String, CaseIterable, Codable, Sendable {
    case contains = "contains"
    case beginsWith = "begins with"
    case endsWith = "ends with"
    case equals = "is"
    case regex = "matches regex"
}

public enum SizeComparator: String, CaseIterable, Codable, Sendable {
    case greaterThan = "is greater than"
    case lessThan = "is less than"
    case equals = "equals"
}

public enum SizeUnit: String, CaseIterable, Codable, Sendable {
    case bytes = "B"
    case kb = "KB"
    case mb = "MB"
    case gb = "GB"
    public var multiplier: Int64 {
        switch self {
        case .bytes: return 1
        case .kb: return 1_000
        case .mb: return 1_000_000
        case .gb: return 1_000_000_000
        }
    }
}

public enum DateRangePreset: String, CaseIterable, Codable, Sendable {
    case today = "today"
    case last7Days = "within 7 days"
    case last30Days = "within 30 days"
    case after = "after"
    case before = "before"
}

public enum SearchCriterionField: String, CaseIterable, Codable, Sendable {
    case name = "Name"
    case ext = "Extension"
    case content = "Content"
    case kind = "Kind"
    case tag = "Tag"
    case labelColor = "Color Label"
    case size = "Size"
    case modified = "Last modified"
    case created = "Created"
    case opened = "Last opened"
}

public struct SearchCriterion: Identifiable, Codable, Equatable, Sendable {
    public var id = UUID()
    public var field: SearchCriterionField = .name
    public var textMode: TextMatchMode = .contains
    public var textValue = ""
    public var negated = false
    public var kindValue: SearchKind = .any
    public var colorValue: FileTags.Color = .red
    public var sizeComparator: SizeComparator = .greaterThan
    public var sizeAmount: String = "100"
    public var sizeUnit: SizeUnit = .kb
    public var datePreset: DateRangePreset = .today
    public var dateValue: Date = Date()

    public init(field: SearchCriterionField = .name, textValue: String = "") {
        self.field = field
        self.textValue = textValue
    }
}

public struct SearchMatchItem: Identifiable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let isSymlink: Bool
    public let size: Int64
    public let modified: Date?
    public let created: Date?
    public let kind: String
    public let tagColors: [FileTags.Color]
    public init(entry: FileEntry, created: Date? = nil, kind: String = "File", tagColors: [FileTags.Color] = []) {
        self.url = entry.url; self.name = entry.name; self.isDirectory = entry.isDirectory
        self.isSymlink = entry.isSymlink; self.size = entry.size; self.modified = entry.modified
        self.created = created; self.kind = kind; self.tagColors = tagColors
    }
}

public struct FileSearchQuery: Sendable {
    public var root: URL
    public var name = ""
    public var regex = false
    public var caseSensitive = false
    public var content = ""
    public var minimumSize: Int64?
    public var maximumSize: Int64?
    public var modifiedAfter: Date?
    public var modifiedBefore: Date?
    public var kind: SearchKind = .any
    public var recursive = true
    public var includeHidden = false
    public var includePackages = false
    public var resultLimit = 1000
    public var contentByteLimit: Int64 = 16 * 1024 * 1024
    public var criteria: [SearchCriterion] = []
    public var useSpotlight = false
    public init(root: URL) { self.root = root }
}

public struct FileSearchResult: Sendable {
    public let items: [FileEntry]
    public let richItems: [SearchMatchItem]
    public let scanned: Int
    public let limited: Bool
    public let oversizedContentFiles: Int
    public let warnings: [String]
}

public enum FileSearch {
    private static let imageExt: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "avif", "svg", "heic", "tiff", "tif", "psd", "ai", "ico", "bmp"]
    private static let videoExt: Set<String> = ["mp4", "mov", "mkv", "webm", "avi", "m4v"]
    private static let audioExt: Set<String> = ["mp3", "wav", "aac", "m4a", "flac", "ogg", "aiff"]
    private static let codeExt: Set<String> = ["swift", "ts", "tsx", "js", "jsx", "mjs", "cjs", "php", "css", "scss", "sass", "less", "html", "htm", "json", "yaml", "yml", "xml", "py", "rb", "go", "rs", "c", "h", "cpp", "m", "mm", "sh", "zsh", "sql", "vue", "svelte", "astro"]
    private static let textExt: Set<String> = ["txt", "md", "markdown", "rtf", "csv", "log", "env", "ini", "toml"]
    private static let archiveExt: Set<String> = ["zip", "tar", "gz", "tgz", "bz2", "tbz2", "xz", "7z", "rar", "dmg"]
    private static let fontExt: Set<String> = ["ttf", "otf", "woff", "woff2"]

    /// Runs either Spotlight-accelerated lookup (when `query.useSpotlight == true`) or an independent deep filesystem scan.
    public static func run(_ query: FileSearchQuery, isCancelled: () -> Bool = { false }) throws -> FileSearchResult {
        guard query.resultLimit > 0, query.contentByteLimit > 0,
              (query.minimumSize ?? 0) >= 0, (query.maximumSize ?? Int64.max) >= (query.minimumSize ?? 0),
              (query.modifiedAfter ?? .distantPast) <= (query.modifiedBefore ?? .distantFuture) else {
            throw NSError(domain: "FinderBreck.Search", code: 1, userInfo: [NSLocalizedDescriptionKey: "Search ranges must be valid and ordered."])
        }

        if query.useSpotlight {
            return try runSpotlight(query, isCancelled: isCancelled)
        }
        return try runDeepScan(query, isCancelled: isCancelled)
    }

    /// Folders whose name contains `text`, from the Spotlight index. Best first. Skips places nobody jumps to.
    public static func folders(named text: String, under root: URL = FileManager.default.homeDirectoryForCurrentUser, limit: Int = 30, control: GitReadControl = GitReadControl()) -> [URL] {
        let words = text.split(whereSeparator: \.isWhitespace).map { "kMDItemFSName == '*\(escapeSpotlight(String($0)).replacingOccurrences(of: "*", with: "\\*"))*'cd" }
        guard !words.isEmpty else { return [] }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = ["-0", "-onlyin", root.path, (["kMDItemContentType == 'public.folder'"] + words).joined(separator: " && ")]
        process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
        guard (try? control.start(process)) != nil else { return [] }
        defer { control.finish() }
        var data = Data()
        while let chunk = try? pipe.fileHandleForReading.read(upToCount: 65536), !chunk.isEmpty {
            data.append(chunk)
            if data.count > 2 * 1024 * 1024 { process.terminate(); break }
        }
        process.waitUntilExit()
        let home = root.path + "/"
        let skipped = ["/node_modules/", "/vendor/", "/.", home + "Library/"]
        let paths = data.split(separator: 0).compactMap { String(data: $0, encoding: .utf8) }.filter { path in !skipped.contains { path.contains($0) } }
        func rank(_ path: String) -> Int {
            let name = (path as NSString).lastPathComponent, depth = path.utf8.lazy.filter { $0 == 47 }.count
            let fit = name.compare(text, options: .caseInsensitive) == .orderedSame ? 0 : name.range(of: text, options: [.anchored, .caseInsensitive]) != nil ? 20 : 40
            return fit + depth
        }
        let ranked: [(path: String, rank: Int)] = paths.map { (path: $0, rank: rank($0)) }
        let best = ranked.sorted { first, second in first.rank == second.rank ? first.path < second.path : first.rank < second.rank }
        return best.prefix(limit).map { URL(fileURLWithPath: $0.path, isDirectory: true) }
    }

    private static func runSpotlight(_ query: FileSearchQuery, isCancelled: () -> Bool) throws -> FileSearchResult {
        var predicates: [String] = []
        let effectiveCriteria = normalizedCriteria(from: query)

        for c in effectiveCriteria {
            switch c.field {
            case .name:
                let val = escapeSpotlight(c.textValue)
                guard !val.isEmpty else { continue }
                switch c.textMode {
                case .contains: predicates.append("kMDItemFSName == '*\(val)*'cd")
                case .beginsWith: predicates.append("kMDItemFSName == '\(val)*'cd")
                case .endsWith: predicates.append("kMDItemFSName == '*\(val)'cd")
                case .equals: predicates.append("kMDItemFSName == '\(val)'cd")
                case .regex: break // Post-filtered below
                }
            case .ext:
                let ext = escapeSpotlight(c.textValue.trimmingCharacters(in: CharacterSet(charactersIn: ". ")))
                guard !ext.isEmpty else { continue }
                predicates.append(c.negated ? "kMDItemFSName != '*.\(ext)'cd" : "kMDItemFSName == '*.\(ext)'cd")
            case .content:
                let val = escapeSpotlight(c.textValue)
                guard !val.isEmpty else { continue }
                predicates.append("kMDItemTextContent == '*\(val)*'cd")
            case .tag:
                let val = escapeSpotlight(c.textValue)
                guard !val.isEmpty else { continue }
                predicates.append("kMDItemUserTags == '*\(val)*'cd")
            case .kind:
                switch c.kindValue {
                case .directory: predicates.append("kMDItemContentType == 'public.folder'")
                case .image: predicates.append("kMDItemContentTypeTree == 'public.image'")
                case .video: predicates.append("kMDItemContentTypeTree == 'public.movie'")
                case .audio: predicates.append("kMDItemContentTypeTree == 'public.audio'")
                case .pdf: predicates.append("kMDItemContentTypeTree == 'com.adobe.pdf'")
                case .application: predicates.append("kMDItemContentTypeTree == 'com.apple.application'")
                case .archive: predicates.append("kMDItemContentTypeTree == 'public.archive'")
                case .font: predicates.append("kMDItemContentTypeTree == 'public.font'")
                default: break
                }
            default: break
            }
        }

        let mdfindQuery = predicates.isEmpty ? "kMDItemFSName == '*'" : predicates.joined(separator: " && ")
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        var args: [String] = ["-0"]
        if query.root.standardizedFileURL.path != "/" {
            args.append(contentsOf: ["-onlyin", query.root.path])
        }
        args.append(mdfindQuery)
        process.arguments = args
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()

        var data = Data()
        let handle = pipe.fileHandleForReading
        while let chunk = try handle.read(upToCount: 65536), !chunk.isEmpty {
            if isCancelled() { process.terminate(); throw CancellationError() }
            data.append(chunk)
            if data.count > 16 * 1024 * 1024 { process.terminate(); break }
        }
        process.waitUntilExit()

        let paths = data.split(separator: 0).compactMap { String(data: $0, encoding: .utf8) }
        var entries: [FileEntry] = []
        var rich: [SearchMatchItem] = []
        var scanned = 0
        var limited = false
        let now = Date()

        for path in paths {
            if isCancelled() { throw CancellationError() }
            scanned += 1
            let url = URL(fileURLWithPath: path)
            if !query.includeHidden && url.lastPathComponent.hasPrefix(".") { continue }
            guard let entry = try? FileEntry(url: url) else { continue }
            guard try matchesAllCriteria(entry: entry, criteria: effectiveCriteria, now: now, query: query, isCancelled: isCancelled, skipContentScan: true) else { continue }
            entries.append(entry)
            rich.append(makeRich(entry))
            if entries.count >= query.resultLimit { limited = true; break }
        }
        let sortedEntries = entries.sorted { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending }
        let sortedRich = rich.sorted { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending }
        return FileSearchResult(items: sortedEntries, richItems: sortedRich, scanned: scanned, limited: limited, oversizedContentFiles: 0, warnings: [])
    }

    private static func runDeepScan(_ query: FileSearchQuery, isCancelled: () -> Bool) throws -> FileSearchResult {
        let rootEntry = try FileEntry(url: query.root)
        guard rootEntry.isDirectory, !rootEntry.isSymlink else { throw FileEngineError.invalidDestination(query.root.path) }
        let expression = query.regex && !query.name.isEmpty ? try NSRegularExpression(pattern: query.name, options: query.caseSensitive ? [] : [.caseInsensitive]) : nil
        let needle = Data(query.content.utf8)
        let extraCriteria = query.criteria
        let now = Date()

        var pending = [query.root], results: [FileEntry] = [], rich: [SearchMatchItem] = [], warnings: [String] = []
        var scanned = 0, oversized = 0, limited = false
        func check() throws { if isCancelled() { throw CancellationError() } }
        func warn(_ error: Error, _ url: URL) { if warnings.count < 20 { warnings.append(url.path + ": " + error.localizedDescription) } }

        search: while let directory = pending.popLast() {
            try check()
            let entries: [FileEntry]
            do { entries = try FileBrowser.listDirectory(at: directory, includeHidden: query.includeHidden) }
            catch { warn(error, directory); continue }
            for entry in entries {
                try check(); scanned += 1
                if entry.isDirectory && query.recursive {
                    let package = (try? entry.url.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true
                    if !package || query.includePackages { pending.append(entry.url) }
                }
                if !matchesKind(entry, kind: query.kind) { continue }
                if let expression {
                    if expression.firstMatch(in: entry.name, range: NSRange(entry.name.startIndex..., in: entry.name)) == nil { continue }
                } else if !query.name.isEmpty {
                    if entry.name.range(of: query.name, options: query.caseSensitive ? [] : [.caseInsensitive]) == nil { continue }
                }
                if let minimum = query.minimumSize, entry.size < minimum { continue }
                if let maximum = query.maximumSize, entry.size > maximum { continue }
                if let after = query.modifiedAfter, (entry.modified ?? .distantPast) < after { continue }
                if let before = query.modifiedBefore, (entry.modified ?? .distantFuture) > before { continue }
                if !needle.isEmpty {
                    if entry.isDirectory || entry.isSymlink { continue }
                    if entry.size > query.contentByteLimit { oversized += 1; continue }
                    do {
                        if try !contains(needle, at: entry.url, limit: query.contentByteLimit, check: check) { continue }
                    } catch is CancellationError { throw CancellationError() }
                    catch { warn(error, entry.url); continue }
                }
                if !extraCriteria.isEmpty {
                    do {
                        guard try matchesAllCriteria(entry: entry, criteria: extraCriteria, now: now, query: query, isCancelled: isCancelled, skipContentScan: false) else { continue }
                    } catch is CancellationError { throw CancellationError() }
                    catch { warn(error, entry.url); continue }
                }
                results.append(entry)
                rich.append(makeRich(entry))
                if results.count >= query.resultLimit { limited = true; break search }
            }
        }
        return FileSearchResult(
            items: results.sorted { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending },
            richItems: rich.sorted { $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending },
            scanned: scanned,
            limited: limited,
            oversizedContentFiles: oversized,
            warnings: warnings
        )
    }

    private static func normalizedCriteria(from query: FileSearchQuery) -> [SearchCriterion] {
        var list = query.criteria
        if !query.name.isEmpty {
            var c = SearchCriterion(field: .name, textValue: query.name)
            c.textMode = query.regex ? .regex : .contains
            list.append(c)
        }
        if !query.content.isEmpty {
            list.append(SearchCriterion(field: .content, textValue: query.content))
        }
        if query.kind != .any {
            var c = SearchCriterion(field: .kind)
            c.kindValue = query.kind
            list.append(c)
        }
        return list
    }

    private static func matchesAllCriteria(entry: FileEntry, criteria: [SearchCriterion], now: Date, query: FileSearchQuery, isCancelled: () -> Bool, skipContentScan: Bool) throws -> Bool {
        for c in criteria {
            switch c.field {
            case .name:
                guard !c.textValue.isEmpty else { continue }
                let options: String.CompareOptions = query.caseSensitive ? [] : [.caseInsensitive]
                let matched: Bool
                switch c.textMode {
                case .contains: matched = entry.name.range(of: c.textValue, options: options) != nil
                case .beginsWith: matched = entry.name.range(of: c.textValue, options: options.union(.anchored)) != nil
                case .endsWith: matched = entry.name.range(of: c.textValue, options: options.union([.anchored, .backwards])) != nil
                case .equals: matched = entry.name.compare(c.textValue, options: options) == .orderedSame
                case .regex:
                    let re = try NSRegularExpression(pattern: c.textValue, options: query.caseSensitive ? [] : [.caseInsensitive])
                    matched = re.firstMatch(in: entry.name, range: NSRange(entry.name.startIndex..., in: entry.name)) != nil
                }
                if !matched { return false }
            case .ext:
                let wanted = c.textValue.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
                guard !wanted.isEmpty else { continue }
                let actual = entry.url.pathExtension.lowercased()
                let isEq = actual == wanted
                if c.negated ? isEq : !isEq { return false }
            case .content:
                guard !c.textValue.isEmpty, !skipContentScan else { continue }
                if entry.isDirectory || entry.isSymlink || entry.size > query.contentByteLimit { return false }
                let needle = Data(c.textValue.utf8)
                if try !contains(needle, at: entry.url, limit: query.contentByteLimit, check: { if isCancelled() { throw CancellationError() } }) { return false }
            case .kind:
                if !matchesKind(entry, kind: c.kindValue) { return false }
            case .tag:
                let needle = c.textValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !needle.isEmpty else { continue }
                let tags = (try? FileTags.read(entry.url)) ?? []
                let matched = c.textMode == .equals
                    ? tags.contains { $0.caseInsensitiveCompare(needle) == .orderedSame }
                    : tags.contains { $0.localizedCaseInsensitiveContains(needle) }
                if !matched { return false }
            case .labelColor:
                if c.colorValue != .none {
                    let colors = FileTags.colorIndices(at: entry.url)
                    if !colors.contains(c.colorValue) { return false }
                }
            case .size:
                guard let number = Int64(c.sizeAmount.trimmingCharacters(in: .whitespaces)), number >= 0 else { continue }
                let threshold = number.multipliedReportingOverflow(by: c.sizeUnit.multiplier).partialValue
                switch c.sizeComparator {
                case .greaterThan: if entry.size <= threshold { return false }
                case .lessThan: if entry.size >= threshold { return false }
                case .equals: if entry.size != threshold { return false }
                }
            case .modified:
                if !matchesDate(entry.modified, preset: c.datePreset, date: c.dateValue, now: now) { return false }
            case .created:
                let created = (try? entry.url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
                if !matchesDate(created, preset: c.datePreset, date: c.dateValue, now: now) { return false }
            case .opened:
                let opened = (try? entry.url.resourceValues(forKeys: [.contentAccessDateKey]))?.contentAccessDate
                if !matchesDate(opened, preset: c.datePreset, date: c.dateValue, now: now) { return false }
            }
        }
        return true
    }

    private static func matchesDate(_ actual: Date?, preset: DateRangePreset, date: Date, now: Date) -> Bool {
        guard let actual else { return false }
        let cal = Calendar.current
        switch preset {
        case .today: return cal.isDateInToday(actual)
        case .last7Days: return actual >= (cal.date(byAdding: .day, value: -7, to: now) ?? now)
        case .last30Days: return actual >= (cal.date(byAdding: .day, value: -30, to: now) ?? now)
        case .after: return actual >= date
        case .before: return actual <= date
        }
    }

    private static func matchesKind(_ entry: FileEntry, kind: SearchKind) -> Bool {
        let ext = entry.url.pathExtension.lowercased()
        switch kind {
        case .any: return true
        case .file: return !entry.isDirectory && !entry.isSymlink
        case .directory: return entry.isDirectory
        case .link: return entry.isSymlink
        case .image: return !entry.isDirectory && imageExt.contains(ext)
        case .video: return !entry.isDirectory && videoExt.contains(ext)
        case .audio: return !entry.isDirectory && audioExt.contains(ext)
        case .pdf: return !entry.isDirectory && ext == "pdf"
        case .code: return !entry.isDirectory && codeExt.contains(ext)
        case .text: return !entry.isDirectory && textExt.contains(ext)
        case .archive: return !entry.isDirectory && archiveExt.contains(ext)
        case .font: return !entry.isDirectory && fontExt.contains(ext)
        case .application: return ext == "app"
        }
    }

    private static func makeRich(_ entry: FileEntry) -> SearchMatchItem {
        let vals = try? entry.url.resourceValues(forKeys: [.creationDateKey, .localizedTypeDescriptionKey])
        return SearchMatchItem(
            entry: entry,
            created: vals?.creationDate,
            kind: vals?.localizedTypeDescription ?? (entry.isDirectory ? "Folder" : "File"),
            tagColors: FileTags.colorIndices(at: entry.url)
        )
    }

    private static func escapeSpotlight(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
    }

    private static func contains(_ needle: Data, at url: URL, limit: Int64, check: () throws -> Void) throws -> Bool {
        let fd = url.path.withCString { Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK) }
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true); defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw FileEngineError.unsupportedItem(url.path) }
        guard info.st_size <= limit else { return false }
        var tail = Data(), read: Int64 = 0
        while read < limit {
            try check()
            let chunk = try handle.read(upToCount: Int(min(Int64(64 * 1024), limit - read))) ?? Data()
            if chunk.isEmpty { return false }
            read += Int64(chunk.count)
            let combined = tail + chunk
            if combined.range(of: needle) != nil { return true }
            tail = Data(combined.suffix(max(0, needle.count - 1)))
        }
        return false
    }
}
