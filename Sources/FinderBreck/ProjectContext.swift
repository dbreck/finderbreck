import Foundation
import FinderBreckCore

struct WordPressContext: Sendable, Equatable {
    let siteName: String
    let siteRoot: URL
    let quickJumps: [(label: String, url: URL)]

    static func == (lhs: WordPressContext, rhs: WordPressContext) -> Bool {
        lhs.siteRoot == rhs.siteRoot
    }
}

/// The nearest `package.json` with scripts to run.
struct NodeContext: Sendable, Equatable {
    let root: URL
    /// npm, pnpm, yarn or bun, going by the lockfile.
    let manager: String
    /// In the order they are written.
    let scripts: [String]
}

struct FolderProjectContext: Sendable, Equatable {
    let wordpress: WordPressContext?
    let node: NodeContext?
    let diskFreeLabel: String?
}

enum ProjectContextDetector {
    static func detect(at directory: URL) -> FolderProjectContext {
        FolderProjectContext(wordpress: detectWordPress(at: directory), node: detectNode(at: directory), diskFreeLabel: diskAvailableLabel(at: directory))
    }

    static func diskAvailableLabel(at url: URL) -> String? {
        guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]),
              let avail = values.volumeAvailableCapacityForImportantUsage else { return nil }
        let availText = ByteCountFormatter.string(fromByteCount: avail, countStyle: .file)
        if let total = values.volumeTotalCapacity {
            let used = max(0, Int64(total) - avail)
            let usedText = ByteCountFormatter.string(fromByteCount: used, countStyle: .file)
            return "\(availText) available, \(usedText) used"
        }
        return "\(availText) available"
    }

    static func detectWordPress(at url: URL) -> WordPressContext? {
        let fm = FileManager.default
        var cursor = url.standardizedFileURL
        var depth = 0
        while cursor.path != "/" && depth < 16 {
            let wpPublic = cursor.appendingPathComponent("app/public/wp-content")
            let directWP = cursor.appendingPathComponent("wp-content")
            if fm.fileExists(atPath: wpPublic.path) {
                return buildWPContext(siteRoot: cursor, wpContent: wpPublic)
            }
            if fm.fileExists(atPath: directWP.path), fm.fileExists(atPath: cursor.appendingPathComponent("wp-config.php").path) {
                return buildWPContext(siteRoot: cursor, wpContent: directWP)
            }
            cursor.deleteLastPathComponent()
            depth += 1
        }
        return nil
    }

    private static func buildWPContext(siteRoot: URL, wpContent: URL) -> WordPressContext {
        let fm = FileManager.default
        var jumps: [(String, URL)] = [("Site Root", siteRoot)]
        let salientChild = wpContent.appendingPathComponent("themes/salient-child")
        if fm.fileExists(atPath: salientChild.path) { jumps.append(("salient-child", salientChild)) }
        let themes = wpContent.appendingPathComponent("themes")
        if fm.fileExists(atPath: themes.path) { jumps.append(("themes", themes)) }
        let plugins = wpContent.appendingPathComponent("plugins")
        if fm.fileExists(atPath: plugins.path) { jumps.append(("plugins", plugins)) }
        let uploads = wpContent.appendingPathComponent("uploads")
        if fm.fileExists(atPath: uploads.path) { jumps.append(("uploads", uploads)) }
        let logs = siteRoot.appendingPathComponent("logs")
        if fm.fileExists(atPath: logs.path) { jumps.append(("logs", logs)) }
        return WordPressContext(siteName: siteRoot.lastPathComponent, siteRoot: siteRoot, quickJumps: jumps)
    }

    static func detectNode(at url: URL) -> NodeContext? {
        guard !url.pathComponents.contains("node_modules") else { return nil }
        var cursor = url.standardizedFileURL
        for _ in 0..<16 where cursor.path != "/" {
            if let data = try? Data(contentsOf: cursor.appendingPathComponent("package.json")) {
                let scripts = scriptNames(in: data)
                return scripts.isEmpty ? nil : NodeContext(root: cursor, manager: packageManager(at: cursor), scripts: scripts)
            }
            cursor.deleteLastPathComponent()
        }
        return nil
    }
    static func scriptNames(in package: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: package) as? [String: Any], let scripts = root["scripts"] as? [String: Any] else { return [] }
        // A dictionary forgets the order, and authors put the important scripts first.
        let text = String(decoding: package, as: UTF8.self)
        let start = text.range(of: "\"scripts\"")?.upperBound ?? text.startIndex
        func place(_ name: String) -> String.Index { text.range(of: "\"\(name)\"", range: start..<text.endIndex)?.lowerBound ?? text.endIndex }
        let placed: [(name: String, place: String.Index)] = scripts.keys.map { (name: $0, place: place($0)) }
        return placed.sorted { first, second in first.place == second.place ? first.name < second.name : first.place < second.place }.map(\.name)
    }
    /// The lockfile may sit higher up, at the root of a monorepo.
    private static func packageManager(at root: URL) -> String {
        let locks = [("bun.lock", "bun"), ("bun.lockb", "bun"), ("pnpm-lock.yaml", "pnpm"), ("yarn.lock", "yarn"), ("package-lock.json", "npm")]
        var cursor = root
        for _ in 0..<5 where cursor.path != "/" {
            if let lock = locks.first(where: { FileManager.default.fileExists(atPath: cursor.appendingPathComponent($0.0).path) }) { return lock.1 }
            if FileManager.default.fileExists(atPath: cursor.appendingPathComponent(".git").path) { break }
            cursor.deleteLastPathComponent()
        }
        return "npm"
    }
}
