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

struct GitBadgeContext: Sendable, Equatable {
    let root: URL
    let branch: String
    let changedCount: Int
}

struct FolderProjectContext: Sendable, Equatable {
    let git: GitBadgeContext?
    let wordpress: WordPressContext?
    let diskFreeLabel: String?
}

enum ProjectContextDetector {
    static func detect(at directory: URL) -> FolderProjectContext {
        let wp = detectWordPress(at: directory)
        let git = detectGit(at: directory)
        let disk = diskAvailableLabel(at: directory)
        return FolderProjectContext(git: git, wordpress: wp, diskFreeLabel: disk)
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

    static func detectGit(at url: URL) -> GitBadgeContext? {
        guard let root = PathFormatter.projectRoot(for: url),
              FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path) else { return nil }
        guard let snap = try? GitStatus.read(at: root) else { return nil }
        let shortBranch = snap.branch.components(separatedBy: "...").first ?? snap.branch
        return GitBadgeContext(root: snap.root, branch: shortBranch, changedCount: snap.entries.count)
    }
}
