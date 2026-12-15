import Foundation

public enum PathCopyFormat: String, CaseIterable, Identifiable, Sendable {
    case posix = "POSIX Path"
    case terminal = "Terminal"
    case shellEscaped = "Shell Escaped"
    case tilde = "Tilde (~/) Path"
    case fileURL = "file:// URL"
    case relative = "Relative to Project"
    case filename = "Filename"
    case stem = "Name Without Extension"
    case markdownLink = "Markdown Link"
    case htmlSnippet = "HTML Snippet"
    case cssURL = "CSS url()"

    public var id: String { rawValue }
}

public enum PathFormatter {
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "avif", "svg", "tiff", "tif", "heic", "ico"]

    public static func format(_ urls: [URL], as style: PathCopyFormat, relativeTo base: URL? = nil, homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        urls.map { format($0, as: style, relativeTo: base, homeDirectory: homeDirectory) }.joined(separator: "\n")
    }

    public static func format(_ url: URL, as style: PathCopyFormat, relativeTo base: URL? = nil, homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        let standardized = url.standardizedFileURL
        let path = standardized.path
        let ext = standardized.pathExtension.lowercased()
        let name = standardized.lastPathComponent
        let stem = standardized.deletingPathExtension().lastPathComponent

        switch style {
        case .posix:
            return path
        case .terminal:
            return terminalEscape(path)
        case .shellEscaped:
            return shellEscape(path)
        case .tilde:
            let home = homeDirectory.standardizedFileURL.path
            if path == home { return "~" }
            if path.hasPrefix(home + "/") {
                return "~" + String(path.dropFirst(home.count))
            }
            return path
        case .fileURL:
            return standardized.absoluteString
        case .relative:
            let anchor = projectRoot(for: standardized) ?? base?.standardizedFileURL
            return relativePath(of: standardized, to: anchor)
        case .filename:
            return name
        case .stem:
            return stem
        case .markdownLink:
            let rel = relativePath(of: standardized, to: projectRoot(for: standardized) ?? base?.standardizedFileURL)
            if imageExtensions.contains(ext) {
                return "![\(stem)](\(rel))"
            }
            return "[\(name)](\(standardized.absoluteString))"
        case .htmlSnippet:
            let rel = relativePath(of: standardized, to: projectRoot(for: standardized) ?? base?.standardizedFileURL)
            if imageExtensions.contains(ext) {
                return "<img src=\"\(rel)\" alt=\"\(stem)\" />"
            }
            if ext == "css" {
                return "<link rel=\"stylesheet\" href=\"\(rel)\" />"
            }
            if ext == "js" || ext == "mjs" {
                return "<script src=\"\(rel)\"></script>"
            }
            return "<a href=\"\(rel)\">\(name)</a>"
        case .cssURL:
            let rel = relativePath(of: standardized, to: projectRoot(for: standardized) ?? base?.standardizedFileURL)
            let prefixed = rel.hasPrefix("/") || rel.hasPrefix("./") || rel.hasPrefix("../") ? rel : "./" + rel
            return "url('\(prefixed)')"
        }
    }

    public static func terminalEscape(_ path: String) -> String {
        guard !path.isEmpty else { return "" }
        let needsEscape = CharacterSet(charactersIn: " \t\n\\\"'`$&|;<>()*?[]{}~!#")
        var out = ""
        out.reserveCapacity(path.count + 8)
        for scalar in path.unicodeScalars {
            if needsEscape.contains(scalar) {
                out.append("\\")
            }
            out.unicodeScalars.append(scalar)
        }
        return out
    }

    public static func shellEscape(_ path: String) -> String {
        guard !path.isEmpty else { return "''" }
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/_-.,:@+")
        if path.unicodeScalars.allSatisfy({ safe.contains($0) }) { return path }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public static func projectRoot(for url: URL) -> URL? {
        let fm = FileManager.default
        var cursor = url.hasDirectoryPath ? url.standardizedFileURL : url.standardizedFileURL.deletingLastPathComponent()
        let markers = [".git", "package.json", "Package.swift", "wp-config.php", "composer.json"]
        var depth = 0
        while cursor.path != "/" && depth < 24 {
            for marker in markers {
                if fm.fileExists(atPath: cursor.appendingPathComponent(marker).path) {
                    return cursor
                }
            }
            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path { break }
            cursor = parent
            depth += 1
        }
        return nil
    }

    public static func relativePath(of url: URL, to base: URL?) -> String {
        guard let base = base?.standardizedFileURL else { return url.lastPathComponent }
        let targetComponents = url.standardizedFileURL.pathComponents
        let baseComponents = base.pathComponents
        var common = 0
        while common < min(targetComponents.count, baseComponents.count),
              targetComponents[common] == baseComponents[common] {
            common += 1
        }
        if common == 0 { return url.standardizedFileURL.path }
        let ups = Array(repeating: "..", count: baseComponents.count - common)
        let remainder = targetComponents[common...]
        let combined = ups + remainder
        return combined.isEmpty ? "." : combined.joined(separator: "/")
    }
}
