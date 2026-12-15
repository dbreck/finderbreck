import Foundation
import Darwin

/// Read-only lstat metadata for the entry itself, without following symbolic links.
public struct FileMetadata: Sendable {
    public struct ExtendedAttribute: Sendable, Equatable {
        public let name: String
        public let bytes: Int64
    }
    public let extendedAttributes: [ExtendedAttribute]
    public let accessControlList: String?
    public let detailWarnings: [String]
    public let logicalBytes: Int64
    public let allocatedBytes: Int64
    public let permissions: UInt16
    public let ownerID: UInt32
    public let groupID: UInt32
    public let linkCount: UInt16
    public let inode: UInt64
    public let flags: UInt32
    public let created: Date
    public let modified: Date
    public let accessed: Date
    public let metadataChanged: Date
    public let linkTarget: String?
    public var octalPermissions: String { String(format: "%04o", Int(permissions)) }
    public var permissionSummary: String {
        let bits: [(UInt16, Character)] = [(0o400,"r"),(0o200,"w"),(0o100,"x"),(0o040,"r"),(0o020,"w"),(0o010,"x"),(0o004,"r"),(0o002,"w"),(0o001,"x")]
        var result = bits.map { permissions & $0.0 == 0 ? Character("-") : $0.1 }
        if permissions & 0o4000 != 0 { result[2] = permissions & 0o100 == 0 ? "S" : "s" }
        if permissions & 0o2000 != 0 { result[5] = permissions & 0o010 == 0 ? "S" : "s" }
        if permissions & 0o1000 != 0 { result[8] = permissions & 0o001 == 0 ? "T" : "t" }
        return String(result)
    }
    public init(url: URL) throws {
        var info = stat()
        guard url.path.withCString({ lstat($0, &info) }) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        logicalBytes = info.st_size; allocatedBytes = info.st_blocks * 512
        permissions = info.st_mode & 0o7777; ownerID = info.st_uid; groupID = info.st_gid
        linkCount = info.st_nlink; inode = info.st_ino; flags = info.st_flags
        func date(_ time: timespec) -> Date { Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1_000_000_000) }
        created = date(info.st_birthtimespec); modified = date(info.st_mtimespec)
        accessed = date(info.st_atimespec); metadataChanged = date(info.st_ctimespec)
        linkTarget = info.st_mode & S_IFMT == S_IFLNK ? try FileManager.default.destinationOfSymbolicLink(atPath: url.path) : nil
        var warnings: [String] = []
        if let acl = url.path.withCString({ acl_get_link_np($0, ACL_TYPE_EXTENDED) }) {
            defer { acl_free(UnsafeMutableRawPointer(acl)) }
            var length = 0
            if let text = acl_to_text(acl, &length) {
                defer { acl_free(text) }
                accessControlList = String(cString: text)
            } else {
                accessControlList = nil
                warnings.append("ACL could not be read: " + String(cString: strerror(errno)))
            }
        } else {
            let code = errno
            accessControlList = nil
            if code != ENOTSUP && code != ENOENT { warnings.append("ACL could not be read: " + String(cString: strerror(code))) }
        }
        var attributes: [ExtendedAttribute] = []
        let count = url.path.withCString { listxattr($0, nil, 0, XATTR_NOFOLLOW) }
        if count >= 0 && count <= 1024 * 1024 {
            var names = [CChar](repeating: 0, count: max(count, 1))
            let actual = url.path.withCString { listxattr($0, &names, count, XATTR_NOFOLLOW) }
            if actual >= 0 && actual <= count {
                for bytes in names.prefix(actual).split(separator: 0) {
                    let name = String(decoding: bytes.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                    let size = url.path.withCString { path in name.withCString { getxattr(path, $0, nil, 0, 0, XATTR_NOFOLLOW) } }
                    if size >= 0 { attributes.append(ExtendedAttribute(name: name, bytes: Int64(size))) }
                    else { warnings.append("Attribute unavailable: " + name) }
                }
            } else { warnings.append("Attribute list changed or could not be read. Refresh Info to retry.") }
        } else { warnings.append("Attribute names could not be read within the 1 MiB limit.") }
        extendedAttributes = attributes.sorted { $0.name < $1.name }
        detailWarnings = warnings
    }
}
