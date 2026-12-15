import Foundation

public enum SyncMode: String, CaseIterable, Sendable { case update = "Update destination", mirror = "Mirror destination", updateBoth = "Update Both" }
public struct SyncPreview: Sendable {
    public let plan: OperationPlan
    public let blockers: [String]
    public let skipped: [String]
    public let copied: Int
    public let replaced: Int
    public let trashed: Int
}
public enum FolderSync {
    /// Update Both copies missing entries both ways and uses newer differing files,
    /// blocking equal-date differences. It has no baseline or deletion propagation.
    /// One-way Update replaces differing files only when source is newer;
    /// Mirror replaces differences and trashes destination-only entries.
    /// No link traversal. Packages are traversed as directories in this mode.
    public static func preview(source: URL, destination: URL, mode: SyncMode, filter: SyncFilter = .init()) throws -> SyncPreview {
        let a = FileSafety.canonical(source), b = FileSafety.canonical(destination)
        guard a != b, !a.hasPrefix(b == "/" ? "/" : b + "/"), !b.hasPrefix(a == "/" ? "/" : a + "/") else {
            throw FileEngineError.recursiveOperation(destination.path)
        }
        let entries = try FolderComparator.compare(left: source, right: destination, compareContents: true, filter: filter).sorted {
            let a = $0.relativePath.split(separator: "/").count, b = $1.relativePath.split(separator: "/").count
            return a == b ? $0.relativePath < $1.relativePath : a < b
        }
        var operations: [FileOperation] = [], blockers: [String] = [], skipped: [String] = []
        var wholeDirectories: [String] = []
        var copied = 0, replaced = 0, trashed = 0
        for entry in entries {
            if wholeDirectories.contains(where: { entry.relativePath.hasPrefix($0 + "/") }) { continue }
            switch entry.status {
            case .same: continue
            case .leftOnly:
                guard let item = entry.left else { continue }
                if filter.isActive && item.isDirectory {
                    let hasIncludedChild = entries.contains { $0.left != nil && $0.relativePath.hasPrefix(entry.relativePath + "/") && $0.left?.isDirectory == false }
                    if filter.include.isEmpty || hasIncludedChild {
                        operations.append(.createDirectory(destination.appendingPathComponent(entry.relativePath)))
                        copied += 1
                    }
                    continue
                }
                operations.append(.copy(source: item.url, destination: destination.appendingPathComponent(entry.relativePath)))
                copied += 1
                if item.isDirectory { wholeDirectories.append(entry.relativePath) }
            case .rightOnly:
                if mode == .updateBoth, let item = entry.right {
                    if filter.isActive && item.isDirectory {
                        let hasIncludedChild = entries.contains { $0.right != nil && $0.relativePath.hasPrefix(entry.relativePath + "/") && $0.right?.isDirectory == false }
                        if filter.include.isEmpty || hasIncludedChild {
                            operations.append(.createDirectory(source.appendingPathComponent(entry.relativePath)))
                            copied += 1
                        }
                    } else {
                        operations.append(.copy(source: item.url, destination: source.appendingPathComponent(entry.relativePath)))
                        copied += 1
                        if item.isDirectory { wholeDirectories.append(entry.relativePath) }
                    }
                    continue
                }
                guard mode == .mirror, let item = entry.right else { skipped.append(entry.relativePath); continue }
                if filter.isActive && item.isDirectory { skipped.append(entry.relativePath + ": directory container retained by scoped Mirror"); continue }
                operations.append(.trash(source: item.url, identity: try FileIdentity(url: item.url), requireEmpty: false))
                trashed += 1
                if item.isDirectory { wholeDirectories.append(entry.relativePath) }
            case .typeConflict:
                blockers.append(entry.relativePath + ": file/folder/link type conflict; resolve explicitly before sync")
            case .different:
                guard let left = entry.left, let right = entry.right else { continue }
                if mode == .updateBoth {
                    guard let leftDate = left.modified, let rightDate = right.modified, leftDate != rightDate else {
                        blockers.append(entry.relativePath + ": different contents with no newer side; choose a direction explicitly")
                        continue
                    }
                    let newer = leftDate > rightDate ? left : right, older = leftDate > rightDate ? right : left
                    operations.append(.replace(source: newer.url, destination: older.url, sourceStamp: try FileStamp(url: newer.url), destinationStamp: try FileStamp(url: older.url)))
                    replaced += 1
                    continue
                }
                if mode == .update && (left.modified ?? .distantPast) <= (right.modified ?? .distantPast) {
                    skipped.append(entry.relativePath + ": source is not newer")
                    continue
                }
                operations.append(.replace(source: left.url, destination: right.url, sourceStamp: try FileStamp(url: left.url), destinationStamp: try FileStamp(url: right.url)))
                replaced += 1
            }
        }
        let plan = OperationPlan(operations: operations)
        if blockers.isEmpty { try plan.validate() }
        return SyncPreview(plan: plan, blockers: blockers, skipped: skipped, copied: copied, replaced: replaced, trashed: trashed)
    }
}
