import Darwin
import Foundation

public enum TagEditMode: String, CaseIterable, Sendable { case add = "Add", remove = "Remove", replace = "Replace All" }
public enum FileTags {
    private static let key = "com.apple.metadata:_kMDItemUserTags"
    public enum Color: Int, CaseIterable, Codable, Sendable {
        case none, gray, green, purple, blue, yellow, red, orange
        public var title: String { String(describing: self).capitalized }
    }
    public static func display(_ raw: String) -> String {
        let fields = raw.components(separatedBy: "\n")
        guard fields.count == 2, let index = Int(fields[1]), let color = Color(rawValue: index), color != .none else { return fields[0] }
        return fields[0] + " (" + color.title + ")"
    }
    private static func name(_ raw: String) -> String { raw.components(separatedBy: "\n")[0] }
    public static func labels(_ url: URL) throws -> [String] { try records(url).map(display) }
    public static func colorIndices(at url: URL) -> [Color] { summary(at: url).colors }
    /// Names and colors for display. Never throws, and reads one attribute.
    public static func summary(at url: URL) -> (names: [String], colors: [Color]) {
        var bytes = Data(count: 8192)
        let size = bytes.withUnsafeMutableBytes { getxattr(url.path, key, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW) }
        guard size > 0,
              let tags = try? PropertyListSerialization.propertyList(from: bytes.prefix(size), format: nil) as? [String] else {
            return ([], [])
        }
        return (tags.map(name), tags.compactMap { raw in
            let fields = raw.components(separatedBy: "\n")
            guard fields.count == 2, let idx = Int(fields[1]), let color = Color(rawValue: idx), color != .none else { return nil }
            return color
        })
    }
    /// Adds the standard tag for a color, or removes every tag that shows it, whatever it is called.
    public static func preview(urls: [URL], color: Color, adding: Bool) throws -> OperationPlan {
        let suffix = "\n" + String(color.rawValue)
        return OperationPlan(operations: try urls.compactMap { url in
            let identity = try FileIdentity(url: url), before = try records(url)
            let after: [String]
            if adding { after = before.contains { $0.hasSuffix(suffix) } ? before : before.filter { name($0) != color.title } + [color.title + suffix] }
            else { after = before.filter { !$0.hasSuffix(suffix) } }
            return before == after ? nil : .setTags(source: url, identity: identity, expected: before, tags: after)
        })
    }
    public static func read(_ url: URL) throws -> [String] {
        try records(url).map(name).sorted()
    }
    // Keep Finder's ordered per-tag records in plans and undo receipts. Writing
    // tagNamesKey alone can silently reset the colors of unrelated tags.
    static func validate(_ tags: [String]) throws {
        var seen = Set<String>()
        for tag in tags {
            let fields = tag.components(separatedBy: "\n")
            guard !fields[0].isEmpty, seen.insert(fields[0]).inserted,
                  !fields[0].contains(where: { $0.isNewline || $0 == "\0" }),
                  fields.count == 1 || (fields.count == 2 && (0...7).map(String.init).contains(fields[1])) else {
                throw NSError(domain: "FinderBreck.Tags", code: 2, userInfo: [NSLocalizedDescriptionKey: "Unrecognized Finder tag metadata. No changes made."])
            }
        }
    }
    private static func withFile<T>(_ url: URL, _ work: (Int32) throws -> T) throws -> T {
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, [S_IFREG, S_IFDIR].contains(info.st_mode & S_IFMT) else { throw FileEngineError.unsupportedItem(url.path) }
        return try work(fd)
    }
    static func records(_ url: URL) throws -> [String] { try withFile(url) { try records(fd: $0) } }
    private static func records(fd: Int32) throws -> [String] {
        var bytes = Data(count: 65536)
        let size = bytes.withUnsafeMutableBytes { fgetxattr(fd, key, $0.baseAddress, $0.count, 0, 0) }
        if size < 0 && errno == ENOATTR { return [] }
        guard size >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        guard let tags = try PropertyListSerialization.propertyList(from: bytes.prefix(size), format: nil) as? [String] else { throw CocoaError(.fileReadCorruptFile) }
        try validate(tags)
        return tags
    }
    public static func normalized(_ names: [String]) throws -> [String] {
        let names = names.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard names.allSatisfy({ !$0.contains(where: { $0.isNewline || $0 == "\0" }) }) else {
            throw NSError(domain: "FinderBreck.Tags", code: 1, userInfo: [NSLocalizedDescriptionKey: "Tag names cannot contain newlines or null characters."])
        }
        return Array(Set(names)).sorted()
    }
    public static func preview(urls: [URL], names: [String], mode: TagEditMode, color: Color? = nil) throws -> OperationPlan {
        let names = try normalized(names)
        return OperationPlan(operations: try urls.compactMap { url in
            let identity = try FileIdentity(url: url), before = try records(url)
            let existing = Dictionary(uniqueKeysWithValues: before.map { (name($0), $0) })
            func record(_ value: String) -> String {
                if color == nil, let original = existing[value] { return original }
                return value + "\n" + String(color?.rawValue ?? 0)
            }
            let after: [String]
            switch mode {
            case .add:
                after = before.map { names.contains(name($0)) ? record(name($0)) : $0 } + names.filter { existing[$0] == nil }.map(record)
            case .remove: after = before.filter { !names.contains(name($0)) }
            case .replace: after = names.map(record)
            }
            return before == after ? nil : .setTags(source: url, identity: identity, expected: before, tags: after)
        })
    }
    static func write(_ tags: [String], to url: URL, identity: FileIdentity, expected: [String]) throws {
        try validate(tags)
        try withFile(url) { fd in
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_ino == identity.inode, info.st_dev == identity.device,
                  try FileIdentity(url: url) == identity, try records(fd: fd) == expected else { throw FileEngineError.changedSource(url.path) }
            if tags.isEmpty {
                guard fremovexattr(fd, key, 0) == 0 || errno == ENOATTR else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            } else {
                let data = try PropertyListSerialization.data(fromPropertyList: tags, format: .binary, options: 0)
                guard data.count <= 65536 else { throw CocoaError(.fileWriteOutOfSpace) }
                guard data.withUnsafeBytes({ fsetxattr(fd, key, $0.baseAddress, $0.count, 0, 0) }) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            }
        }
    }
}
