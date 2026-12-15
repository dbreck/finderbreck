import Foundation

/// Reviewed one-way merge. Real folders recurse; packages and links stay atomic.
/// Replacements preserve old files in Trash. Destination-only entries are retained.
public enum FolderMerge {
    public static func preview(left: URL, right: URL, policy: ConflictPolicy, overrides: [String: ConflictPolicy] = [:]) throws -> TransferPreview {
        var operations: [FileOperation] = [], skipped: [URL] = []
        try walk(left: left, right: right) { sources, destination in
            let items = try TransferPreview.make(sources: sources, destination: destination, move: false, policy: policy, overrides: overrides)
            operations += items.plan.operations; skipped += items.skipped
        }
        let plan = OperationPlan(operations: operations); try plan.validate()
        return TransferPreview(plan: plan, skipped: skipped)
    }
    /// Atomic conflicts only; matching ordinary folders are traversal containers.
    public static func conflicts(left: URL, right: URL) throws -> [URL] {
        var result: [URL] = []
        try walk(left: left, right: right) { sources, destination in
            result += sources.filter { FileSafety.exists(destination.appendingPathComponent($0.lastPathComponent)) }
        }
        return result.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }
    private static func walk(left: URL, right: URL, visit: ([URL], URL) throws -> Void) throws {
        let a = FileSafety.canonical(left), b = FileSafety.canonical(right)
        guard a != b, !a.hasPrefix(b == "/" ? "/" : b + "/"), !b.hasPrefix(a == "/" ? "/" : a + "/") else { throw FileEngineError.recursiveOperation(right.path) }
        guard try FileEntry(url: left).isDirectory, try FileEntry(url: right).isDirectory else { throw FileEngineError.invalidDestination(right.path) }
        func descend(_ source: URL, _ destination: URL) throws {
            var atomic: [URL] = []
            for entry in try FileBrowser.listDirectory(at: source, includeHidden: true) {
                let target = destination.appendingPathComponent(entry.name)
                let targetEntry = try? FileEntry(url: target)
                let sourcePackage = (try? entry.url.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true
                let targetPackage = (try? target.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true
                if entry.isDirectory, targetEntry?.isDirectory == true, !sourcePackage, !targetPackage { try descend(entry.url, target) }
                else { atomic.append(entry.url) }
            }
            try visit(atomic, destination)
        }
        try descend(left, right)
    }
}
