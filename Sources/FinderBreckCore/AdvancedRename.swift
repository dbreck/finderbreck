import Foundation
import Darwin

public enum RenameDateSource: String, Codable, CaseIterable, Sendable {
    case current = "Current date", created = "File created", modified = "File modified"
}
public struct RenameFileDates: Sendable {
    public let created: Date
    public let modified: Date
    public init(url: URL) throws {
        var info = stat()
        guard url.path.withCString({ lstat($0, &info) }) == 0 else { throw FileEngineError.missingSource(url.path) }
        func date(_ value: timespec) -> Date { Date(timeIntervalSince1970: Double(value.tv_sec) + Double(value.tv_nsec) / 1_000_000_000) }
        created = date(info.st_birthtimespec); modified = date(info.st_mtimespec)
    }
    public static func read(_ urls: [URL]) throws -> [String: RenameFileDates] {
        var result: [String: RenameFileDates] = [:]
        for url in urls { result[url.path] = try RenameFileDates(url: url) }
        return result
    }
}

public enum RenameTarget: String, Codable, CaseIterable, Sendable { case full = "Full name", stem = "Name without extension", ext = "Extension" }
public enum RenameCase: String, Codable, CaseIterable, Sendable { case unchanged = "Unchanged", lower = "lowercase", upper = "UPPERCASE", title = "Title Case", webSlug = "kebab-case (web slug)" }
public enum RenameStep: String, Codable, CaseIterable, Sendable { case replace = "Replace", casing = "Case", affixes = "Prefix/suffix", numbering = "Numbering", date = "Date" }
public struct AdvancedRenameRule: Codable, Sendable {
    public var target: RenameTarget = .stem
    public var find = ""
    public var replacement = ""
    public var regex = false
    public var casing: RenameCase = .unchanged
    public var prefix = ""
    public var suffix = ""
    public var numbered = false
    public var start = 1
    public var digits = 3
    public var datePrefix = false
    /// Nil preserves the current-date behavior of old saved presets.
    public var dateSource: RenameDateSource?
    public var stepOrder: [RenameStep]?
    public var steps: [RenameStep] { stepOrder ?? RenameStep.allCases }
    public init() {}
    public func name(for original: String, index: Int, date: Date) throws -> String {
        let file = URL(fileURLWithPath: original)
        let ext = file.pathExtension
        let stem = file.deletingPathExtension().lastPathComponent
        var value = target == .full ? original : target == .stem ? stem : ext
        guard steps.count == RenameStep.allCases.count, Set(steps) == Set(RenameStep.allCases) else {
            throw FileEngineError.invalidName("Each rename step must occur exactly once")
        }
        for step in steps {
            switch step {
            case .replace:
                if !find.isEmpty {
                    if regex {
                        let expression = try NSRegularExpression(pattern: find)
                        value = expression.stringByReplacingMatches(in: value, range: NSRange(value.startIndex..., in: value), withTemplate: replacement)
                    } else { value = value.replacingOccurrences(of: find, with: replacement) }
                }
            case .casing:
                switch casing {
                case .unchanged: break
                case .lower: value = value.lowercased()
                case .upper: value = value.uppercased()
                case .title: value = value.capitalized
                case .webSlug:
                    let folded = value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
                    let cleaned = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "-" }
                    value = String(cleaned).split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-")
                }
            case .affixes: value = prefix + value + suffix
            case .numbering:
                if numbered {
                    let (number, overflow) = start.addingReportingOverflow(index)
                    guard !overflow, number >= 0, (1...12).contains(digits) else { throw FileEngineError.invalidName("Numbering range") }
                    let text = String(number)
                    value += "-" + String(repeating: "0", count: max(0, digits - text.count)) + text
                }
            case .date:
                if datePrefix {
                    let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
                    formatter.dateFormat = "yyyy-MM-dd"
                    value = formatter.string(from: date) + "-" + value
                }
            }
        }
        let result: String
        switch target {
        case .full: result = value
        case .stem: result = value + (ext.isEmpty ? "" : "." + ext)
        case .ext: result = stem + (value.isEmpty ? "" : "." + value)
        }
        try FileSafety.validName(result)
        return result
    }
    public func resolvedDate(for url: URL, fallback: Date, fileDates: [String: RenameFileDates]?) throws -> Date {
        guard datePrefix, let source = dateSource, source != .current else { return fallback }
        let metadata: RenameFileDates
        if let fileDates {
            guard let value = fileDates[url.path] else { throw FileEngineError.missingSource(url.path) }
            metadata = value
        } else { metadata = try RenameFileDates(url: url) }
        return source == .created ? metadata.created : metadata.modified
    }
    public func preview(urls: [URL], date: Date, fileDates: [String: RenameFileDates]? = nil) throws -> OperationPlan {
        var operations: [FileOperation] = []
        for (index, url) in urls.enumerated() {
            let name = try name(for: url.lastPathComponent, index: index, date: resolvedDate(for: url, fallback: date, fileDates: fileDates))
            if name != url.lastPathComponent { operations.append(.rename(source: url, newName: name)) }
        }
        return OperationPlan(operations: operations)
    }
}
