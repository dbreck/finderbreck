import Foundation
import CryptoKit
import CommonCrypto
import Darwin

public enum ChecksumAlgorithm: String, CaseIterable, Sendable, Identifiable {
    case md5 = "MD5", sha1 = "SHA-1", sha224 = "SHA-224", sha256 = "SHA-256", sha384 = "SHA-384", sha512 = "SHA-512"
    public var id: String { rawValue }
}
public struct ChecksumResult: Sendable, Identifiable {
    public let algorithm: ChecksumAlgorithm
    public let digest: String
    public var id: ChecksumAlgorithm { algorithm }
    public func matches(_ expected: String) -> Bool {
        digest == expected.filter { !$0.isWhitespace }.lowercased()
    }
}
// Mutable hash state is confined to one synchronous file read.
private struct DigestWorker {
    let update: (Data) -> Void
    let finish: () -> String
    init<H: HashFunction>(_ initial: H) {
        var hash = initial
        update = { hash.update(data: $0) }
        finish = { hash.finalize().map { String(format: "%02x", $0) }.joined() }
    }
    init(sha224: Void) {
        var context = CC_SHA256_CTX()
        CC_SHA224_Init(&context)
        update = { data in data.withUnsafeBytes { _ = CC_SHA224_Update(&context, $0.baseAddress, CC_LONG(data.count)) } }
        finish = {
            var bytes = [UInt8](repeating: 0, count: Int(CC_SHA224_DIGEST_LENGTH))
            CC_SHA224_Final(&bytes, &context)
            return bytes.map { String(format: "%02x", $0) }.joined()
        }
    }
    static func make(_ algorithm: ChecksumAlgorithm) -> DigestWorker {
        switch algorithm {
        case .md5: return DigestWorker(Insecure.MD5())
        case .sha1: return DigestWorker(Insecure.SHA1())
        case .sha224: return DigestWorker(sha224: ())
        case .sha256: return DigestWorker(SHA256())
        case .sha384: return DigestWorker(SHA384())
        case .sha512: return DigestWorker(SHA512())
        }
    }
}
public enum FileDigest {
    public static func sha256(_ url: URL, isCancelled: () -> Bool = { false }) throws -> String {
        try calculate(url, algorithms: [.sha256], isCancelled: isCancelled)[0].digest
    }
    /// Computes selected algorithms in one bounded-memory data-fork read.
    public static func calculate(_ url: URL, algorithms: [ChecksumAlgorithm] = ChecksumAlgorithm.allCases, isCancelled: () -> Bool = { false }) throws -> [ChecksumResult] {
        if isCancelled() { throw CancellationError() }
        let selected = ChecksumAlgorithm.allCases.filter { algorithms.contains($0) }
        guard !selected.isEmpty else { return [] }
        let before = try FileStamp(url: url)
        let fd = url.path.withCString { Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK) }
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true); defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw FileEngineError.unsupportedItem(url.path) }
        guard info.st_dev == before.identity.device, info.st_ino == before.identity.inode else { throw FileEngineError.changedSource(url.path) }
        let workers = selected.map(DigestWorker.make)
        while true {
            if isCancelled() { throw CancellationError() }
            let data = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if data.isEmpty { break }
            for worker in workers { worker.update(data) }
        }
        guard try FileStamp(url: url) == before else {
            throw NSError(domain: "FinderBreck.Checksum", code: 1, userInfo: [NSLocalizedDescriptionKey: "File changed during checksum calculation. Calculate again."])
        }
        return zip(selected, workers).map { ChecksumResult(algorithm: $0.0, digest: $0.1.finish()) }
    }
}
public struct SizeSummary: Sendable {
    public var logicalBytes: Int64 = 0
    public var allocatedBytes: Int64 = 0
    public var files = 0
    public var folders = 0
    public var links = 0
    public var warnings: [String] = []
}
public struct SizeRow: Identifiable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let summary: SizeSummary
    public let directory: Bool
}
public struct FolderSizeResult: Sendable {
    public let total: SizeSummary
    public let children: [SizeRow]
}
public enum FolderSize {
    /// Logical regular-file bytes, including hidden/package contents. Links are
    /// counted without traversal; hard links count once per path, not per inode.
    public static func measure(_ root: URL, isCancelled: () -> Bool = { false }) throws -> SizeSummary {
        var result = SizeSummary(), pending = [(root, true)]
        while let (url, isRoot) = pending.popLast() {
            if isCancelled() { throw CancellationError() }
            do {
                let item = try FileEntry(url: url)
                if item.isSymlink { result.links += 1; continue }
                if item.isDirectory {
                    if !isRoot { result.folders += 1 }
                    let children = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
                    pending += children.map { ($0, false) }
                } else {
                    var info = stat()
                    guard url.path.withCString({ lstat($0, &info) }) == 0, info.st_mode & S_IFMT == S_IFREG else { throw FileEngineError.unsupportedItem(url.path) }
                    let (sum, overflow) = result.logicalBytes.addingReportingOverflow(info.st_size)
                    guard !overflow else { throw NSError(domain: "FinderBreck.Size", code: 1, userInfo: [NSLocalizedDescriptionKey: "Byte count overflow"] ) }
                    let (allocated, allocationOverflow) = info.st_blocks.multipliedReportingOverflow(by: 512)
                    let (allocatedSum, totalOverflow) = result.allocatedBytes.addingReportingOverflow(allocated)
                    guard allocated >= 0, !allocationOverflow, !totalOverflow else { throw FileEngineError.unsupportedItem(url.path) }
                    result.logicalBytes = sum; result.allocatedBytes = allocatedSum; result.files += 1
                }
            } catch {
                if result.warnings.count < 20 { result.warnings.append(url.path + ": " + error.localizedDescription) }
            }
        }
        return result
    }
    public static func browse(_ root: URL, isCancelled: () -> Bool = { false }) throws -> FolderSizeResult {
        let entry = try FileEntry(url: root)
        guard entry.isDirectory, !entry.isSymlink else { throw FileEngineError.invalidDestination(root.path) }
        let items = try FileBrowser.listDirectory(at: root, includeHidden: true)
        var total = SizeSummary(), rows: [SizeRow] = []
        for item in items {
            if isCancelled() { throw CancellationError() }
            let summary = try measure(item.url, isCancelled: isCancelled)
            let (sum, overflow) = total.logicalBytes.addingReportingOverflow(summary.logicalBytes)
            guard !overflow else { throw FileEngineError.unsupportedItem(root.path) }
            let (allocatedSum, allocationOverflow) = total.allocatedBytes.addingReportingOverflow(summary.allocatedBytes)
            guard !allocationOverflow else { throw FileEngineError.unsupportedItem(root.path) }
            total.logicalBytes = sum; total.allocatedBytes = allocatedSum; total.files += summary.files; total.links += summary.links
            total.folders += summary.folders + (item.isDirectory ? 1 : 0)
            total.warnings = Array((total.warnings + summary.warnings).prefix(20))
            rows.append(SizeRow(url: item.url, summary: summary, directory: item.isDirectory && !item.isSymlink))
        }
        return FolderSizeResult(total: total, children: rows.sorted { $0.summary.logicalBytes > $1.summary.logicalBytes })
    }
}
