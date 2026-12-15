import Foundation
import CryptoKit
import Darwin

/// Guards replacement receipt files while tolerating macOS-managed MACL changes.
/// All other xattrs (including resource forks), ACLs, ownership, flags and data are checked.
struct BackupFingerprint: Codable, Equatable, Sendable {
    let digest: String
    let owner: UInt32
    let group: UInt32
    let flags: UInt32
    let acl: String?
    let attributes: [String: String]
    init(url: URL) throws {
        let before = try FileStamp(url: url)
        var info = stat()
        guard url.path.withCString({ lstat($0, &info) }) == 0 else { throw FileEngineError.missingSource(url.path) }
        owner = info.st_uid; group = info.st_gid; flags = info.st_flags
        if info.st_mode & S_IFMT == S_IFLNK {
            let target = try FileManager.default.destinationOfSymbolicLink(atPath: url.path)
            digest = Self.hash(Data(target.utf8))
        } else { digest = try FileDigest.sha256(url) }
        if let value = url.path.withCString({ acl_get_link_np($0, ACL_TYPE_EXTENDED) }) {
            defer { acl_free(UnsafeMutableRawPointer(value)) }
            var length = 0
            guard let text = acl_to_text(value, &length) else { throw Self.posix() }
            defer { acl_free(text) }
            acl = String(cString: text)
        } else {
            guard errno == ENOENT || errno == ENOTSUP else { throw Self.posix() }
            acl = nil
        }
        let count = url.path.withCString { listxattr($0, nil, 0, XATTR_NOFOLLOW) }
        guard count >= 0 else { throw Self.posix() }
        var names = [CChar](repeating: 0, count: count)
        let actual = url.path.withCString { listxattr($0, &names, names.count, XATTR_NOFOLLOW) }
        guard actual >= 0, actual <= count else { throw Self.posix() }
        var result: [String: String] = [:]
        for bytes in names.prefix(actual).split(separator: 0) {
            let name = String(decoding: bytes.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if name == "com.apple.macl" { continue }
            let length = url.path.withCString { path in name.withCString { getxattr(path, $0, nil, 0, 0, XATTR_NOFOLLOW) } }
            // Fail before replacing anything when metadata cannot be verified within this bound.
            guard length >= 0, length <= 64 * 1024 * 1024 else { throw FileEngineError.unsupportedItem(url.path) }
            var data = Data(count: length)
            let read = data.withUnsafeMutableBytes { buffer in url.path.withCString { path in name.withCString { getxattr(path, $0, buffer.baseAddress, length, 0, XATTR_NOFOLLOW) } } }
            guard read == length else { throw FileEngineError.changedSource(url.path) }
            result[name] = Self.hash(data)
        }
        guard try FileStamp(url: url) == before else { throw FileEngineError.changedSource(url.path) }
        attributes = result
    }
    private static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    private static func posix() -> NSError { NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
}
