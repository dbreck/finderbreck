import Foundation
import Darwin

/// Shared bounded reads and metadata-preserving saves for explicit file editors.
enum EditableFileContent {
    static func validate(_ url: URL, expected: FileStamp, limit: Int) throws {
        guard url.isFileURL, expected.mode & S_IFMT == S_IFREG else { throw FileEngineError.unsupportedItem(url.path) }
        guard expected.size <= limit else { throw NSError(domain: "FinderBreck.Editor", code: 1, userInfo: [NSLocalizedDescriptionKey: "This file exceeds the editor's \(limit)-byte limit."]) }
        guard try FileStamp(url: url) == expected else { throw FileEngineError.changedSource(url.path) }
        var info = stat()
        guard url.path.withCString({ lstat($0, &info) }) == 0, info.st_nlink == 1 else {
            throw NSError(domain: "FinderBreck.Editor", code: 2, userInfo: [NSLocalizedDescriptionKey: "Editing files with multiple hard links is not supported."])
        }
    }
    static func load(_ url: URL, limit: Int) throws -> (Data, FileStamp) {
        // Opened before it is described: a server settles a new file's times when the file is first opened.
        // Not waiting keeps a pipe from hanging here. It is refused just below.
        let fd = url.path.withCString { Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK) }
        guard fd >= 0 else { throw errno == ELOOP ? FileEngineError.unsupportedItem(url.path) : NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        let stamp = try FileStamp(url: url)
        try validate(url, expected: stamp, limit: limit)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_ino == stamp.identity.inode, info.st_dev == stamp.identity.device else { throw FileEngineError.changedSource(url.path) }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit, try FileStamp(url: url) == stamp else { throw FileEngineError.changedSource(url.path) }
        return (data, stamp)
    }
    static func save(_ data: Data, to url: URL, expected: FileStamp, limit: Int) throws -> [FileOperation] {
        guard data.count <= limit else { throw FileEngineError.unsupportedItem("Edited content exceeds the size limit.") }
        try validate(url, expected: expected, limit: limit)
        let staging = url.deletingLastPathComponent().appendingPathComponent(".FinderBreck-edit-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: staging) }
        try FileManager.default.copyItem(at: url, to: staging)
        let handle = try FileHandle(forWritingTo: staging)
        do {
            try handle.truncate(atOffset: 0); try handle.write(contentsOf: data); try handle.synchronize(); try handle.close()
        } catch { try? handle.close(); throw error }
        try validate(url, expected: expected, limit: limit)
        guard ServerFiles.hasTrash(for: url) else {
            // Nowhere to keep the old version, so this saves the way other editors do: the finished file takes its place in one step.
            guard rename(staging.path, url.path) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: url.path]) }
            return []
        }
        return try OperationPlan(operations: [.replace(source: staging, destination: url, sourceStamp: FileStamp(url: staging), destinationStamp: expected)]).execute()
    }
}
