import Foundation
import Darwin

/// Identity of the directory entry itself (including a symlink), not its resolved target.
public struct FileIdentity: Sendable, Equatable, Codable {
    let device: Int32
    let inode: UInt64
    let birthSeconds: Int
    let birthNanoseconds: Int
    public init(url: URL) throws {
        var info = stat()
        guard url.path.withCString({ lstat($0, &info) }) == 0 else { throw FileEngineError.missingSource(url.path) }
        device = info.st_dev; inode = info.st_ino
        birthSeconds = info.st_birthtimespec.tv_sec; birthNanoseconds = info.st_birthtimespec.tv_nsec
    }
}
