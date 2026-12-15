import Foundation

/// Case-sensitive glob rules. Patterns without '/' match a basename anywhere;
/// slash patterns match the relative path. Exclusions also prune directory subtrees.
public struct SyncFilter: Hashable, Sendable {
    public var include: [String]
    public var exclude: [String]
    public init(include: [String] = [], exclude: [String] = []) {
        self.include = include.filter { !$0.isEmpty }; self.exclude = exclude.filter { !$0.isEmpty }
    }
    public var isActive: Bool { !include.isEmpty || !exclude.isEmpty }
    public func excludes(_ path: String) -> Bool { exclude.contains { Self.matches($0, path: path) } }
    public func includes(_ path: String) -> Bool { include.isEmpty || include.contains { Self.matches($0, path: path) } }
    public static func matches(_ pattern: String, path: String) -> Bool {
        let value = pattern.contains("/") ? path : (path as NSString).lastPathComponent
        let chars = Array(pattern)
        var regex = "^", index = 0
        while index < chars.count {
            switch chars[index] {
            case "*":
                if index + 1 < chars.count && chars[index + 1] == "*" {
                    index += 1
                    if index + 1 < chars.count && chars[index + 1] == "/" { regex += "(?:.*/)?"; index += 1 }
                    else { regex += ".*" }
                } else { regex += "[^/]*" }
            case "?": regex += "[^/]"
            default: regex += NSRegularExpression.escapedPattern(for: String(chars[index]))
            }
            index += 1
        }
        regex += "$"
        return value.range(of: regex, options: .regularExpression) != nil
    }
}
