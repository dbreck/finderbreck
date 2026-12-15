import Foundation
import Darwin

/// Identity and change metadata used to refuse stale reviewed replacements.
public struct FileStamp: Equatable, Sendable, Codable {
    public let identity: FileIdentity
    let size: Int64
    let modifiedSeconds: Int
    let modifiedNanos: Int
    let changedSeconds: Int
    let changedNanos: Int
    let mode: UInt16
    private var backupFingerprint: BackupFingerprint?
    public init(url: URL) throws {
        identity = try FileIdentity(url: url)
        var value = stat()
        guard url.path.withCString({ lstat($0, &value) }) == 0 else { throw FileEngineError.missingSource(url.path) }
        size = value.st_size; modifiedSeconds = value.st_mtimespec.tv_sec; modifiedNanos = value.st_mtimespec.tv_nsec
        changedSeconds = value.st_ctimespec.tv_sec; changedNanos = value.st_ctimespec.tv_nsec; mode = value.st_mode
    }
    static func backup(url: URL, fingerprint: BackupFingerprint) throws -> FileStamp {
        var stamp = try FileStamp(url: url); stamp.backupFingerprint = fingerprint; return stamp
    }
    func matches(_ url: URL) throws -> Bool {
        let current = try FileStamp(url: url)
        guard let backupFingerprint else { return self == current }
        guard identity == current.identity, size == current.size, mode == current.mode,
              modifiedSeconds == current.modifiedSeconds, modifiedNanos == current.modifiedNanos else { return false }
        return try BackupFingerprint(url: url) == backupFingerprint
    }

}
