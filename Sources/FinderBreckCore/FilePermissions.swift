import Foundation
import Darwin

public struct PermissionState: Codable, Equatable, Sendable {
    public let identity: FileIdentity
    public let mode: UInt16
    public let owner: UInt32
    public let group: UInt32
    public let flags: UInt32
    public let acl: String?
    public let directory: Bool
    public var octal: String { String(format: "%03o", Int(mode)) }
}
public enum FilePermissions {
    public static func read(_ url: URL) throws -> PermissionState {
        try withDescriptor(url) { fd, identity in try read(fd, identity: identity, url: url) }
    }
    public static func preview(urls: [URL], mode: UInt16) throws -> OperationPlan {
        try validateMode(mode)
        return OperationPlan(operations: try urls.compactMap { url in
            let state = try read(url)
            try validate(mode, for: state)
            return state.mode == mode ? nil : .setPermissions(source: url, expected: state, mode: mode)
        })
    }
    public static func validateMode(_ mode: UInt16) throws {
        guard mode <= 0o777, mode & 0o400 != 0 else { throw NSError(domain: "FinderBreck.Permissions", code: 1, userInfo: [NSLocalizedDescriptionKey: "Use ordinary read/write/execute bits and keep owner Read enabled so guarded Undo can reopen the item."] ) }
    }
    public static func validate(_ mode: UInt16, for state: PermissionState) throws {
        try validateMode(mode)
        guard !state.directory || mode & 0o100 != 0 else {
            throw NSError(domain: "FinderBreck.Permissions", code: 3, userInfo: [NSLocalizedDescriptionKey: "Keep owner Execute enabled for folders so their contents remain traversable."])
        }
    }
    static func apply(_ mode: UInt16, to url: URL, expected: PermissionState) throws -> FileOperation {
        try validate(mode, for: expected)
        return try withDescriptor(url) { fd, identity in
            guard try read(fd, identity: identity, url: url) == expected else { throw FileEngineError.changedSource(url.path) }
            guard fchmod(fd, mode_t(mode)) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            let after = try read(fd, identity: identity, url: url)
            guard after.mode == mode else { throw FileEngineError.changedSource(url.path) }
            return .setPermissions(source: url, expected: after, mode: expected.mode)
        }
    }
    private static func withDescriptor<T>(_ url: URL, body: (Int32, FileIdentity) throws -> T) throws -> T {
        let identity = try FileIdentity(url: url)
        // Metadata descriptor avoids reading file contents; owner-read remains required for reopen/Undo.
        let fd = url.path.withCString { Darwin.open($0, O_EVTONLY | O_NOFOLLOW | O_NONBLOCK) }
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer { Darwin.close(fd) }
        return try body(fd, identity)
    }
    private static func read(_ fd: Int32, identity: FileIdentity, url: URL) throws -> PermissionState {
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        guard info.st_dev == identity.device, info.st_ino == identity.inode,
              info.st_birthtimespec.tv_sec == identity.birthSeconds, info.st_birthtimespec.tv_nsec == identity.birthNanoseconds else { throw FileEngineError.changedSource(url.path) }
        let type = info.st_mode & S_IFMT
        guard (type == S_IFREG && info.st_nlink == 1) || type == S_IFDIR else { throw FileEngineError.unsupportedItem(url.path) }
        guard info.st_uid == getuid(), info.st_mode & 0o7000 == 0 else {
            throw NSError(domain: "FinderBreck.Permissions", code: 2, userInfo: [NSLocalizedDescriptionKey: "Only your own regular files and folders without special mode bits can be edited here. Hard-linked files and symlinks are refused."])
        }
        var aclText: String?
        if let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) {
            defer { acl_free(UnsafeMutableRawPointer(acl)) }
            var length = 0
            guard let text = acl_to_text(acl, &length) else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            defer { acl_free(text) }
            aclText = String(cString: text)
        } else if errno != ENOENT && errno != ENOTSUP {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        return PermissionState(identity: identity, mode: info.st_mode & 0o777, owner: info.st_uid, group: info.st_gid, flags: info.st_flags, acl: aclText, directory: type == S_IFDIR)
    }
}
