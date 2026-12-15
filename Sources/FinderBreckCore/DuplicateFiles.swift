import Foundation
import Darwin

public struct DuplicateGroup: Identifiable, Sendable {
    public var id: String { digest }
    public let digest: String
    public let size: Int64
    public let files: [URL]
}
public struct DuplicateResult: Sendable {
    public let groups: [DuplicateGroup]
    public let scannedFiles: Int
    public let hashedFiles: Int
    public let warnings: [String]
}
public enum DuplicateFiles {
    /// Read-only SHA-256 candidates. Data forks only; metadata is excluded. Hidden files
    /// and packages are scanned, symlinks are skipped, and hard links count per path.
    public static func find(in root: URL, isCancelled: () -> Bool = { false }) throws -> DuplicateResult {
        let entry = try FileEntry(url: root)
        guard entry.isDirectory, !entry.isSymlink else { throw FileEngineError.invalidDestination(root.path) }
        var pending = [root], bySize: [Int64: [URL]] = [:], warnings: [String] = []
        func warn(_ url: URL, _ error: Error) {
            if warnings.count < 20 { warnings.append(url.path + ": " + error.localizedDescription) }
        }
        while let directory = pending.popLast() {
            if isCancelled() { throw CancellationError() }
            do {
                for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                    if isCancelled() { throw CancellationError() }
                    do {
                        let item = try FileEntry(url: url)
                        if item.isSymlink { continue }
                        if item.isDirectory { pending.append(url); continue }
                        var info = stat()
                        guard url.path.withCString({ lstat($0, &info) }) == 0, info.st_mode & S_IFMT == S_IFREG else { continue }
                        bySize[info.st_size, default: []].append(url)
                    } catch { warn(url, error) }
                }
            } catch is CancellationError { throw CancellationError() }
              catch { warn(directory, error) }
        }
        var groups: [DuplicateGroup] = [], hashed = 0
        for size in bySize.keys.sorted() {
            guard let files = bySize[size], files.count > 1 else { continue }
            var byHash: [String: [(URL, FileStamp)]] = [:]
            for url in files.sorted(by: { $0.path < $1.path }) {
                if isCancelled() { throw CancellationError() }
                do {
                    let stamp = try FileStamp(url: url)
                    let hash = try FileDigest.sha256(url, isCancelled: isCancelled)
                    guard stamp == (try FileStamp(url: url)), stamp.size == size else { throw FileEngineError.changedSource(url.path) }
                    hashed += 1; byHash[hash, default: []].append((url, stamp))
                } catch is CancellationError { throw CancellationError() }
                  catch { warn(url, error) }
            }
            for (digest, candidates) in byHash where candidates.count > 1 {
                let stable = candidates.compactMap { url, stamp -> URL? in
                    guard (try? FileStamp(url: url)) == stamp else { warn(url, FileEngineError.changedSource(url.path)); return nil }
                    return url
                }
                if stable.count > 1 { groups.append(DuplicateGroup(digest: digest, size: size, files: stable)) }
            }
        }
        return DuplicateResult(groups: groups.sorted { $0.size == $1.size ? $0.digest < $1.digest : $0.size > $1.size }, scannedFiles: bySize.values.reduce(0) { $0 + $1.count }, hashedFiles: hashed, warnings: warnings)
    }
}
