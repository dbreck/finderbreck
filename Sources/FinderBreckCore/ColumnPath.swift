import Foundation

/// Lexical paths preserve symlink navigation. No filesystem traversal is required to rebuild a trail.
public enum ColumnPath {
    public static func directories(root: URL, current: URL) -> [URL] {
        let root = root.standardizedFileURL, current = current.standardizedFileURL
        guard root == current || current.path.hasPrefix(root.path == "/" ? "/" : root.path + "/") else { return [current] }
        var result = [current], cursor = current
        while cursor.path != root.path {
            let parent = cursor.deletingLastPathComponent()
            guard parent.path != cursor.path else { break }
            result.insert(parent, at: 0); cursor = parent
        }
        return result
    }
    public static func destination(directory: URL, selected: [(url: URL, directory: Bool)]) -> URL {
        selected.count == 1 && selected[0].directory ? selected[0].url : directory
    }
}
