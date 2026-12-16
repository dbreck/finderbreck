import Foundation
import Darwin

public enum DirectoryListingError: LocalizedError, Equatable, Sendable {
    case missingOriginal(name: String, target: String)

    public var errorDescription: String? {
        switch self {
        case .missingOriginal(let name, let target):
            return "“\(name)” is a link, and the folder it points to can’t be found: \(target)"
        }
    }
}

/// Enumerates a folder the way it is shown on screen.
///
/// Foundation refuses to list a URL that is itself a symbolic link (ENOTDIR), even when the link
/// points at a healthy folder. The listing goes through the link's target, and every child comes
/// back under the path the user navigated, so breadcrumbs and column trails keep the link.
public enum DirectoryListing {
    public struct Child: Sendable {
        /// The path as navigated. Links in the trail are preserved.
        public let url: URL
        /// Where the entry was enumerated. Carries the prefetched resource values.
        public let source: URL
    }

    public static func isSymbolicLink(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFLNK
    }

    /// What `url` points to when `url` itself is a symbolic link. Nil for ordinary paths and broken links.
    public static func linkTarget(of url: URL) -> URL? {
        guard isSymbolicLink(url) else { return nil }
        return resolved(url)
    }

    /// Every link in the path resolved, or nil when nothing exists there.
    /// Uses realpath: `resolvingSymlinksInPath()` strips `/private`, which hands back `/tmp`, another link.
    public static func resolved(_ url: URL) -> URL? {
        guard let real = realpath(url.path, nil) else { return nil }
        defer { free(real) }
        return URL(fileURLWithPath: String(cString: real))
    }

    public static func children(of directory: URL, includeHidden: Bool = false, keys: [URLResourceKey] = []) throws -> [Child] {
        let source: URL
        if isSymbolicLink(directory) {
            guard let target = resolved(directory) else {
                let stored = try? FileManager.default.destinationOfSymbolicLink(atPath: directory.path)
                throw DirectoryListingError.missingOriginal(name: directory.lastPathComponent, target: stored ?? "unknown location")
            }
            source = target
        } else {
            source = directory
        }
        let entries = try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: keys,
            options: includeHidden ? [] : [.skipsHiddenFiles])
        guard let first = entries.first, first.deletingLastPathComponent().path != directory.path else {
            return entries.map { Child(url: $0, source: $0) }
        }
        // hasDirectoryPath carries the trailing slash, which is part of URL equality.
        return entries.map { Child(url: directory.appendingPathComponent($0.lastPathComponent, isDirectory: $0.hasDirectoryPath), source: $0) }
    }
}
