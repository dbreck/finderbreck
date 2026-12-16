import Foundation

/// What Git says about one entry in a folder.
public enum GitMark: String, Sendable, Equatable {
    case modified, added, untracked, renamed, conflict, ignored
    /// A folder with changes somewhere inside.
    case inside
    /// The letter editors use. Folders get a dot instead.
    public var letter: String {
        switch self {
        case .modified: return "M"
        case .added: return "A"
        case .untracked: return "U"
        case .renamed: return "R"
        case .conflict: return "!"
        case .inside: return "●"
        case .ignored: return ""
        }
    }
    public var title: String {
        switch self {
        case .modified: return "Modified"
        case .added: return "Added"
        case .untracked: return "Untracked"
        case .renamed: return "Renamed"
        case .conflict: return "Conflict"
        case .inside: return "Contains changes"
        case .ignored: return "Ignored by Git"
        }
    }
}

public struct FolderGitState: Sendable, Equatable {
    public let root: URL
    public let branch: String
    public let changedCount: Int
    /// By entry name, for the folder that was asked about.
    public let marks: [String: GitMark]
}

public enum FolderGit {
    /// The repository holding `folder`, found without starting a process. Nil outside Git, and inside `.git` itself.
    public static func root(of folder: URL) -> URL? {
        var cursor = DirectoryListing.resolved(folder) ?? folder.standardizedFileURL
        guard !cursor.pathComponents.contains(".git") else { return nil }
        while cursor.path != "/" {
            if FileManager.default.fileExists(atPath: cursor.appendingPathComponent(".git").path) { return cursor }
            cursor.deleteLastPathComponent()
        }
        return nil
    }

    public static func state(of folder: URL, names: [String], snapshot: GitStatusSnapshot) -> FolderGitState {
        let real = (DirectoryListing.resolved(folder) ?? folder).path, root = (DirectoryListing.resolved(snapshot.root) ?? snapshot.root).path
        let prefix = real == root ? "" : String(real.dropFirst(root == "/" ? 1 : root.count + 1)) + "/"
        var marks = marks(in: prefix, entries: snapshot.entries, names: names)
        let unmarked = names.filter { marks[$0] == nil }
        for name in (try? GitStatus.ignored(unmarked, in: URL(fileURLWithPath: real))) ?? [] { marks[name] = .ignored }
        return FolderGitState(root: snapshot.root, branch: snapshot.branch.components(separatedBy: "...").first ?? snapshot.branch,
            changedCount: snapshot.entries.count, marks: marks)
    }

    /// `prefix` is the folder's path inside the repository, ending in a slash, or empty for the root.
    static func marks(in prefix: String, entries: [GitStatusEntry], names: [String]) -> [String: GitMark] {
        var marks: [String: GitMark] = [:]
        for entry in entries {
            // Git reports a new folder once, so everything below it is new too.
            if entry.path.hasSuffix("/"), prefix.hasPrefix(entry.path) { return Dictionary(names.map { ($0, .untracked) }, uniquingKeysWith: { first, _ in first }) }
            guard entry.path.hasPrefix(prefix) else { continue }
            let rest = entry.path.dropFirst(prefix.count)
            let parts = rest.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: true)
            guard let first = parts.first else { continue }
            let name = String(first), next = parts.count > 1 ? (entry.isConflict ? .conflict : .inside) : mark(for: entry)
            if marks[name] != .conflict { marks[name] = next }
        }
        return marks
    }
    private static func mark(for entry: GitStatusEntry) -> GitMark {
        if entry.isConflict { return .conflict }
        switch entry.indexStatus {
        case "?": return .untracked
        case "!": return .ignored
        case "A": return .added
        case "R", "C": return .renamed
        default: return .modified
        }
    }
}
