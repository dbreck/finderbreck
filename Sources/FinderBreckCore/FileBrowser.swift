import Foundation
import Darwin

public struct FileEntry: Identifiable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let isSymlink: Bool
    public let size: Int64
    public let modified: Date?
    public let kind: String

    public init(url: URL) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let type = attributes[.type] as? FileAttributeType
        self.url = url
        name = url.lastPathComponent
        isSymlink = type == .typeSymbolicLink
        isDirectory = type == .typeDirectory
        size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        modified = attributes[.modificationDate] as? Date
        kind = isSymlink ? "Symbolic Link" : isDirectory ? "Folder" : url.pathExtension.isEmpty ? "File" : "\(url.pathExtension.uppercased()) File"
    }
}

public enum FileBrowser {
    public static func listDirectory(at url: URL, includeHidden: Bool = false) throws -> [FileEntry] {
        let urls = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil,
            options: includeHidden ? [] : [.skipsHiddenFiles])
        return try urls.map(FileEntry.init).sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

public enum FileEngineError: LocalizedError, Sendable {
    case invalidName(String), missingSource(String), destinationExists(String)
    case invalidDestination(String), recursiveOperation(String), duplicateSource(String)
    case unsupportedItem(String), changedSource(String)

    public var errorDescription: String? {
        switch self {
        case .invalidName(let name): return "Invalid file name: \(name)"
        case .missingSource(let path): return "Source does not exist: \(path)"
        case .destinationExists(let path): return "Destination already exists: \(path). Nothing will be overwritten."
        case .invalidDestination(let path): return "Destination parent is not an existing folder: \(path)"
        case .recursiveOperation(let path): return "A folder cannot be copied or moved into itself: \(path)"
        case .duplicateSource(let path): return "A source occurs more than once in this operation: \(path)"
        case .changedSource(let path): return "Operation refused because the reviewed filesystem item changed: \(path)"
        case .unsupportedItem(let path): return "Unsupported filesystem item: \(path)"
        }
    }
}

enum FileSafety {
    static func exists(_ url: URL) -> Bool {
        var info = stat()
        return url.path.withCString { lstat($0, &info) } == 0
    }

    static func canonical(_ url: URL) -> String {
        let normalized = url.standardizedFileURL
        if exists(normalized) { return normalized.resolvingSymlinksInPath().path }
        // Foundation may leave the entire path unresolved when its final component does not exist.
        return normalized.deletingLastPathComponent().resolvingSymlinksInPath()
            .appendingPathComponent(normalized.lastPathComponent).path
    }

    static func validName(_ name: String) throws {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
            throw FileEngineError.invalidName(name)
        }
    }

    static func targetKey(_ url: URL) -> String {
        // Resolve the parent, but preserve a symbolic link's own directory entry.
        let parent = url.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        let sensitive = (try? parent.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]))?.volumeSupportsCaseSensitiveNames ?? false
        let path = parent.appendingPathComponent(url.lastPathComponent).path.precomposedStringWithCanonicalMapping
        return sensitive ? path : path.lowercased()
    }
}
