import Foundation
import Darwin

/// What is different about files on a server: usually no Trash, and often nowhere to put macOS's extra file attributes.
public enum ServerFiles {
    public static func isRemote(_ url: URL) -> Bool {
        var volume = statfs()
        // The item itself may be a link or not exist yet. Its folder is always on the right volume.
        return statfs(url.deletingLastPathComponent().path, &volume) == 0 && volume.f_flags & UInt32(MNT_LOCAL) == 0
    }
    /// Disks in this Mac always have a Trash or can make one. A server has to be asked.
    public static func hasTrash(for url: URL) -> Bool {
        guard isRemote(url) else { return true }
        return (try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: url, create: false)) != nil
    }
    static func needsCopy(moving source: URL, to destination: URL) throws -> Bool {
        guard isRemote(destination) else { return false }
        var from = stat(), into = stat()
        guard lstat(source.path, &from) == 0 else { throw FileEngineError.missingSource(source.path) }
        guard stat(destination.deletingLastPathComponent().path, &into) == 0 else { throw FileEngineError.invalidDestination(destination.path) }
        return from.st_dev != into.st_dev
    }
    /// Copies, checks that everything arrived, and only then removes the original.
    static func move(_ source: URL, to destination: URL, control: CopyControl) throws {
        // Refused before anything is written, so the clean-up below can only touch what this made.
        guard !FileSafety.exists(destination) else { throw FileEngineError.destinationExists(destination.path) }
        do {
            try ControlledCopy.copy(source: source, destination: destination, control: control)
            guard try contents(of: source) == contents(of: destination) else {
                throw NSError(domain: "FinderBreck.Server", code: 1, userInfo: [NSLocalizedDescriptionKey: "“\(source.lastPathComponent)” didn’t arrive on the server complete, so the original was kept."])
            }
            guard control.checkpoint() else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(ECANCELED)) }
        } catch {
            if (error as NSError).domain != NSPOSIXErrorDomain || (error as NSError).code != Int(EEXIST) { try? FileManager.default.removeItem(at: destination) }
            throw error
        }
        try FileManager.default.removeItem(at: source)
    }
    /// The size of every file, by its place in the folder. Folders and links count as present.
    static func contents(of root: URL) throws -> [String: Int64] {
        func size(_ path: String) throws -> Int64 {
            var info = stat()
            guard lstat(path, &info) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: path]) }
            return info.st_mode & S_IFMT == S_IFREG ? Int64(info.st_size) : -1
        }
        var found = ["": try size(root.path)]
        guard found[""] == -1, let inside = FileManager.default.enumerator(atPath: root.path) else { return found }
        // Composed and decomposed accents are the same name, and servers don't agree on which to use.
        for case let path as String in inside where !(path as NSString).lastPathComponent.hasPrefix("._") { found[path.precomposedStringWithCanonicalMapping] = try size(root.path + "/" + path) }
        return found
    }
}
