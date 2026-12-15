import Foundation
import Darwin

public enum FinderAlias {
    /// Explicit Open only: do not mount missing volumes or show resolution dialogs.
    public static func resolveIfAlias(_ url: URL) throws -> URL? {
        guard try url.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile == true else { return nil }
        return try URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting])
    }

    public static func preview(sources: [URL], destination: URL? = nil) throws -> OperationPlan {
        let operations = try sources.map { source in
            FileOperation.alias(source: source, destination: (destination ?? source.deletingLastPathComponent()).appendingPathComponent(source.lastPathComponent + " alias"), identity: try FileIdentity(url: source))
        }
        let plan = OperationPlan(operations: operations); try plan.validate(); return plan
    }
    static func create(source: URL, destination: URL, identity: FileIdentity) throws {
        guard try FileIdentity(url: source) == identity else { throw FileEngineError.changedSource(source.path) }
        // Bookmark writers may overwrite. Confine them to a private staging directory,
        // then install the finished alias using an exclusive move.
        let staging = destination.deletingLastPathComponent().appendingPathComponent(".FinderBreck-alias-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: staging) }
        let temporary = staging.appendingPathComponent("item.alias")
        let data = try source.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
        try URL.writeBookmarkData(data, to: temporary)
        guard try FileIdentity(url: source) == identity else { throw FileEngineError.changedSource(source.path) }
        try FileManager.default.moveItem(at: temporary, to: destination)
    }
}
