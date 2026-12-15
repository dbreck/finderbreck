import Foundation
import Darwin

public enum ComparisonStatus: String, Sendable { case same, different, leftOnly, rightOnly, typeConflict }

public struct ComparisonEntry: Identifiable, Sendable {
    public var id: String { relativePath }
    public let relativePath: String
    public let status: ComparisonStatus
    public let left: FileEntry?
    public let right: FileEntry?
}

public enum FolderComparator {
    /// Metadata comparison, not byte equality. Regular files use size and modification date;
    /// symbolic links use their stored destination string and are never traversed.
    public static func compare(left: URL, right: URL, compareContents: Bool = false, filter: SyncFilter = .init()) throws -> [ComparisonEntry] {
        let lhs = try inventory(left, filter: filter)
        let rhs = try inventory(right, filter: filter)
        return try Set(lhs.keys).union(rhs.keys).sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { path in
            let l = lhs[path], r = rhs[path]
            let status: ComparisonStatus
            switch (l, r) {
            case (.some(let a), .some(let b)):
                if a.isDirectory != b.isDirectory || a.isSymlink != b.isSymlink { status = .typeConflict }
                else if a.isSymlink {
                    let aTarget = try FileManager.default.destinationOfSymbolicLink(atPath: a.url.path)
                    let bTarget = try FileManager.default.destinationOfSymbolicLink(atPath: b.url.path)
                    status = aTarget == bTarget ? .same : .different
                } else if a.isDirectory { status = .same }
                else if compareContents { status = try equalContents(a.url, b.url) ? .same : .different }
                else { status = a.size == b.size && a.modified == b.modified ? .same : .different }
            case (.some, .none): status = .leftOnly
            case (.none, .some): status = .rightOnly
            case (.none, .none): preconditionFailure("Union contains an absent key")
            }
            return ComparisonEntry(relativePath: path, status: status, left: l, right: r)
        }
    }

    /// Compares regular-file data forks in bounded chunks. Does not follow final symlinks
    /// or open special files, and refuses detected mutations during the read.
    private static func equalContents(_ left: URL, _ right: URL) throws -> Bool {
        func opened(_ url: URL) throws -> (FileHandle, stat) {
            let fd = url.path.withCString { Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK) }
            guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
                close(fd); throw FileEngineError.unsupportedItem(url.path)
            }
            return (FileHandle(fileDescriptor: fd, closeOnDealloc: true), info)
        }
        let (a, beforeA) = try opened(left); defer { try? a.close() }
        let (b, beforeB) = try opened(right); defer { try? b.close() }
        if beforeA.st_size != beforeB.st_size { return false }
        var equal = true
        while true {
            let x = try a.read(upToCount: 1024 * 1024) ?? Data()
            let y = try b.read(upToCount: 1024 * 1024) ?? Data()
            if x != y { equal = false; break }
            if x.isEmpty { break }
        }
        func unchanged(_ handle: FileHandle, _ before: stat) -> Bool {
            var after = stat()
            return fstat(handle.fileDescriptor, &after) == 0 && before.st_size == after.st_size &&
                before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec && before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec &&
                before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec && before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec
        }
        guard unchanged(a, beforeA), unchanged(b, beforeB) else {
            throw NSError(domain: "FinderBreck.Compare", code: 1, userInfo: [NSLocalizedDescriptionKey: "A file changed during comparison. Compare again."])
        }
        return equal
    }

    private static func inventory(_ root: URL, filter: SyncFilter) throws -> [String: FileEntry] {
        let rootEntry = try FileEntry(url: root)
        guard rootEntry.isDirectory, !rootEntry.isSymlink else { throw FileEngineError.invalidDestination(root.path) }
        var entries: [String: FileEntry] = [:]
        var pending: [(URL, String)] = [(root, "")]
        while let (directory, prefix) = pending.popLast() {
            for entry in try FileBrowser.listDirectory(at: directory, includeHidden: true) {
                let relative = prefix.isEmpty ? entry.name : prefix + "/" + entry.name
                if filter.excludes(relative) { continue }
                if entry.isDirectory || filter.includes(relative) { entries[relative] = entry }
                if entry.isDirectory && !entry.isSymlink { pending.append((entry.url, relative)) }
            }
        }
        return entries
    }
}
