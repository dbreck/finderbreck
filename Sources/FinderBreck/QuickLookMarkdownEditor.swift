import SwiftUI
import AppKit

enum MarkdownFormatAction: Equatable, Sendable {
    case heading(Int)
    case bold
    case italic
    case strikethrough
    case inlineCode
    case codeBlock
    case bulletList
    case numberedList
    case checklist
    case blockquote
    case link
    case horizontalRule
}

struct MarkdownEditResult: Equatable, Sendable {
    let replaceRange: NSRange
    let replacement: String
    let newSelection: NSRange
}

/// Pure, undo-friendly Markdown text transforms operating on UTF-16 NSRanges (matching NSTextView).
enum MarkdownEditTransform {
    static func apply(_ action: MarkdownFormatAction, to text: String, selection: NSRange) -> MarkdownEditResult {
        let ns = text as NSString
        let safeLoc = min(max(0, selection.location), ns.length)
        let safeLen = min(max(0, selection.length), ns.length - safeLoc)
        let range = NSRange(location: safeLoc, length: safeLen)

        switch action {
        case .bold:
            return toggleWrap(ns, range: range, prefix: "**", suffix: "**")
        case .italic:
            return toggleWrap(ns, range: range, prefix: "*", suffix: "*", avoidDouble: "**")
        case .strikethrough:
            return toggleWrap(ns, range: range, prefix: "~~", suffix: "~~")
        case .inlineCode:
            return toggleWrap(ns, range: range, prefix: "`", suffix: "`")
        case .codeBlock:
            return applyCodeBlock(ns, range: range)
        case .heading(let level):
            return toggleHeading(ns, range: range, level: min(6, max(1, level)))
        case .bulletList:
            return toggleLinePrefix(ns, range: range, mode: .bullet)
        case .numberedList:
            return toggleLinePrefix(ns, range: range, mode: .numbered)
        case .checklist:
            return toggleLinePrefix(ns, range: range, mode: .checklist)
        case .blockquote:
            return toggleLinePrefix(ns, range: range, mode: .quote)
        case .link:
            return applyLink(ns, range: range)
        case .horizontalRule:
            return insertHorizontalRule(ns, range: range)
        }
    }

    private static func toggleWrap(
        _ ns: NSString,
        range: NSRange,
        prefix: String,
        suffix: String,
        avoidDouble: String? = nil
    ) -> MarkdownEditResult {
        let pLen = (prefix as NSString).length
        let sLen = (suffix as NSString).length
        let selected = ns.substring(with: range)

        // Case 1: Selection itself includes the delimiters (e.g. **word**).
        if selected.hasPrefix(prefix), selected.hasSuffix(suffix), (selected as NSString).length >= pLen + sLen {
            let isDouble = avoidDouble.map { selected.hasPrefix($0) && selected.hasSuffix($0) && !selected.hasPrefix($0 + prefix) } ?? false
            if !isDouble {
                let innerRange = NSRange(location: pLen, length: (selected as NSString).length - pLen - sLen)
                let inner = (selected as NSString).substring(with: innerRange)
                return MarkdownEditResult(
                    replaceRange: range,
                    replacement: inner,
                    newSelection: NSRange(location: range.location, length: (inner as NSString).length)
                )
            }
        }

        // Case 2: Delimiters sit immediately outside the selection.
        if range.location >= pLen, NSMaxRange(range) + sLen <= ns.length {
            let before = ns.substring(with: NSRange(location: range.location - pLen, length: pLen))
            let after = ns.substring(with: NSRange(location: NSMaxRange(range), length: sLen))
            if before == prefix && after == suffix {
                var blockedByDouble = false
                if let avoidDouble {
                    let dLen = (avoidDouble as NSString).length
                    if range.location >= dLen, NSMaxRange(range) + dLen <= ns.length {
                        let before2 = ns.substring(with: NSRange(location: range.location - dLen, length: dLen))
                        let after2 = ns.substring(with: NSRange(location: NSMaxRange(range), length: dLen))
                        if before2 == avoidDouble && after2 == avoidDouble {
                            // Only treat as pure bold (not bold+italic) if not 3 asterisks.
                            let hasThirdBefore = range.location >= dLen + pLen
                                && ns.substring(with: NSRange(location: range.location - dLen - pLen, length: pLen)) == prefix
                            if !hasThirdBefore { blockedByDouble = true }
                        }
                    }
                }
                if !blockedByDouble {
                    let outer = NSRange(location: range.location - pLen, length: range.length + pLen + sLen)
                    return MarkdownEditResult(
                        replaceRange: outer,
                        replacement: selected,
                        newSelection: NSRange(location: outer.location, length: range.length)
                    )
                }
            }
        }

        // Case 3: Wrap selection (or insert empty pair with cursor inside).
        let wrapped = prefix + selected + suffix
        return MarkdownEditResult(
            replaceRange: range,
            replacement: wrapped,
            newSelection: NSRange(location: range.location + pLen, length: range.length)
        )
    }

    private static func applyCodeBlock(_ ns: NSString, range: NSRange) -> MarkdownEditResult {
        let selected = ns.substring(with: range)
        let needsLeadingNewline = range.location > 0 && ns.character(at: range.location - 1) != 0x0A
        let needsTrailingNewline = NSMaxRange(range) < ns.length && ns.character(at: NSMaxRange(range)) != 0x0A
        let lead = needsLeadingNewline ? "\n" : ""
        let trail = needsTrailingNewline ? "\n" : ""
        let openFence = "\(lead)```\n"
        let closeFence = "\n```\(trail)"
        let replacement = openFence + selected + closeFence
        let selStart = range.location + (openFence as NSString).length
        return MarkdownEditResult(
            replaceRange: range,
            replacement: replacement,
            newSelection: NSRange(location: selStart, length: (selected as NSString).length)
        )
    }

    private static func lineBlockRange(_ ns: NSString, range: NSRange) -> NSRange {
        // When selection ends right at the start of a new line (non-empty), exclude that trailing line.
        let effective = (range.length > 0 && NSMaxRange(range) > 0 && ns.character(at: NSMaxRange(range) - 1) == 0x0A)
            ? NSRange(location: range.location, length: range.length - 1)
            : range
        var full = ns.lineRange(for: effective)
        // Strip trailing newline from the replacement range so line breaks below stay untouched.
        if full.length > 0 && ns.character(at: NSMaxRange(full) - 1) == 0x0A {
            full.length -= 1
        }
        return full
    }

    private static func toggleHeading(_ ns: NSString, range: NSRange, level: Int) -> MarkdownEditResult {
        let blockRange = lineBlockRange(ns, range: range)
        let block = ns.substring(with: blockRange)
        let lines = block.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let targetPrefix = String(repeating: "#", count: level) + " "

        let allAlreadyTarget = lines.allSatisfy { $0.hasPrefix(targetPrefix) }
        let updated = lines.map { line -> String in
            let stripped = stripHeadingPrefix(line)
            return allAlreadyTarget ? stripped : targetPrefix + stripped
        }
        let replacement = updated.joined(separator: "\n")
        return MarkdownEditResult(
            replaceRange: blockRange,
            replacement: replacement,
            newSelection: NSRange(location: blockRange.location + (replacement as NSString).length, length: 0)
        )
    }

    private static func stripHeadingPrefix(_ line: String) -> String {
        var idx = line.startIndex
        var hashes = 0
        while idx < line.endIndex && line[idx] == "#" && hashes < 6 {
            hashes += 1
            idx = line.index(after: idx)
        }
        if hashes > 0 && idx < line.endIndex && (line[idx] == " " || line[idx] == "\t") {
            return String(line[line.index(after: idx)...])
        }
        return line
    }

    private enum LinePrefixMode { case bullet, numbered, checklist, quote }

    private static func toggleLinePrefix(_ ns: NSString, range: NSRange, mode: LinePrefixMode) -> MarkdownEditResult {
        let blockRange = lineBlockRange(ns, range: range)
        let block = ns.substring(with: blockRange)
        let lines = block.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        let nonEmpty = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let targets = nonEmpty.isEmpty ? lines : nonEmpty

        let alreadyFormatted: Bool = {
            switch mode {
            case .bullet:
                return targets.allSatisfy { line in
                    let t = line.trimmingCharacters(in: .whitespaces)
                    return (t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("+ "))
                        && !t.hasPrefix("- [ ] ") && !t.hasPrefix("- [x] ") && !t.hasPrefix("- [X] ")
                }
            case .numbered:
                return targets.allSatisfy { matchesOrderedPrefix($0.trimmingCharacters(in: .whitespaces)) != nil }
            case .checklist:
                return targets.allSatisfy { line in
                    let t = line.trimmingCharacters(in: .whitespaces)
                    return t.hasPrefix("- [ ] ") || t.hasPrefix("- [x] ") || t.hasPrefix("- [X] ")
                }
            case .quote:
                return targets.allSatisfy { $0.trimmingCharacters(in: .whitespaces).hasPrefix(">") }
            }
        }()

        var number = 1
        let updated = lines.map { line -> String in
            let indent = leadingWhitespace(line)
            let rest = String(line.dropFirst(indent.count))
            if rest.isEmpty && lines.count > 1 { return line }

            switch mode {
            case .quote:
                if alreadyFormatted {
                    if rest.hasPrefix("> ") { return indent + String(rest.dropFirst(2)) }
                    if rest.hasPrefix(">") { return indent + String(rest.dropFirst(1)) }
                    return line
                }
                return indent + "> " + rest

            case .bullet:
                let cleaned = stripListPrefix(rest)
                return alreadyFormatted ? indent + cleaned : indent + "- " + cleaned

            case .checklist:
                let cleaned = stripListPrefix(rest)
                return alreadyFormatted ? indent + cleaned : indent + "- [ ] " + cleaned

            case .numbered:
                let cleaned = stripListPrefix(rest)
                if alreadyFormatted { return indent + cleaned }
                defer { number += 1 }
                return indent + "\(number). " + cleaned
            }
        }

        let replacement = updated.joined(separator: "\n")
        return MarkdownEditResult(
            replaceRange: blockRange,
            replacement: replacement,
            newSelection: NSRange(location: blockRange.location + (replacement as NSString).length, length: 0)
        )
    }

    private static func leadingWhitespace(_ line: String) -> String {
        var idx = line.startIndex
        while idx < line.endIndex && (line[idx] == " " || line[idx] == "\t") {
            idx = line.index(after: idx)
        }
        return String(line[..<idx])
    }

    private static func stripListPrefix(_ rest: String) -> String {
        if rest.hasPrefix("- [ ] ") || rest.hasPrefix("- [x] ") || rest.hasPrefix("- [X] ") {
            return String(rest.dropFirst(6))
        }
        if rest.hasPrefix("- ") || rest.hasPrefix("* ") || rest.hasPrefix("+ ") {
            return String(rest.dropFirst(2))
        }
        if let afterOrdered = matchesOrderedPrefix(rest) {
            return afterOrdered
        }
        return rest
    }

    private static func matchesOrderedPrefix(_ rest: String) -> String? {
        var idx = rest.startIndex
        while idx < rest.endIndex && rest[idx].isNumber { idx = rest.index(after: idx) }
        guard idx > rest.startIndex, idx < rest.endIndex, rest[idx] == "." || rest[idx] == ")" else { return nil }
        let after = rest.index(after: idx)
        guard after < rest.endIndex, rest[after] == " " || rest[after] == "\t" else { return nil }
        return String(rest[rest.index(after: after)...])
    }

    private static func applyLink(_ ns: NSString, range: NSRange) -> MarkdownEditResult {
        let selected = ns.substring(with: range)
        let trimmed = selected.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && (trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://")) {
            let label = "link"
            let replacement = "[\(label)](\(trimmed))"
            return MarkdownEditResult(
                replaceRange: range,
                replacement: replacement,
                newSelection: NSRange(location: range.location + 1, length: (label as NSString).length)
            )
        }
        let label = selected.isEmpty ? "text" : selected
        let placeholderURL = "https://"
        let replacement = "[\(label)](\(placeholderURL))"
        if selected.isEmpty {
            return MarkdownEditResult(
                replaceRange: range,
                replacement: replacement,
                newSelection: NSRange(location: range.location + 1, length: (label as NSString).length)
            )
        }
        let urlOffset = range.location + 1 + (label as NSString).length + 2
        return MarkdownEditResult(
            replaceRange: range,
            replacement: replacement,
            newSelection: NSRange(location: urlOffset, length: (placeholderURL as NSString).length)
        )
    }

    private static func insertHorizontalRule(_ ns: NSString, range: NSRange) -> MarkdownEditResult {
        let prefix = (range.location > 0 && ns.character(at: range.location - 1) != 0x0A) ? "\n\n" : (range.location > 0 ? "\n" : "")
        let replacement = "\(prefix)---\n\n"
        return MarkdownEditResult(
            replaceRange: range,
            replacement: replacement,
            newSelection: NSRange(location: range.location + (replacement as NSString).length, length: 0)
        )
    }
}

/// Bear / Obsidian-style live Markdown syntax styling applied directly to an editable NSTextStorage
/// without ever mutating characters, keeping cursor, IME, and undo stack intact.
@MainActor enum QuickLookLiveMarkdownStyler {
    static let maxLiveStyledBytes = 256 * 1024

    private static let inlineCodeRegex = try! NSRegularExpression(pattern: "(`+)([^`\\n]+?)\\1")
    private static let boldItalicRegex = try! NSRegularExpression(pattern: "(\\*\\*\\*|___)(?!\\s)(.+?)(?<!\\s)\\1")
    private static let boldRegex = try! NSRegularExpression(pattern: "(?<!\\*)(\\*\\*|__)(?!\\s)(.+?)(?<!\\s)\\1(?!\\*)")
    private static let italicRegex = try! NSRegularExpression(pattern: "(?<!\\*)(\\*(?!\\s)([^\\*\\n]+?)(?<!\\s)\\*)(?!\\*)")
    private static let strikeRegex = try! NSRegularExpression(pattern: "(~~)(?!\\s)(.+?)(?<!\\s)\\1")
    private static let linkRegex = try! NSRegularExpression(pattern: "(\\[)([^\\]\\n]+)(\\]\\()([^\\)\\n]+)(\\))")

    private static func scaled(_ size: CGFloat, zoom: CGFloat) -> CGFloat {
        (size * zoom * 2).rounded() / 2
    }

    static func baseTypingAttributes(formatted: Bool, zoom: CGFloat) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = (formatted ? 4.0 : 3.5) * zoom
        let font = formatted
            ? NSFont.systemFont(ofSize: scaled(13.5, zoom: zoom), weight: .regular)
            : NSFont.monospacedSystemFont(ofSize: scaled(12.5, zoom: zoom), weight: .regular)
        return [
            .font: font,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style
        ]
    }

    static func stylePlainText(_ storage: NSTextStorage, zoom: CGFloat) {
        let fullRange = NSRange(location: 0, length: storage.length)
        let attrs = baseTypingAttributes(formatted: false, zoom: zoom)
        storage.beginEditing()
        storage.setAttributes(attrs, range: fullRange)
        storage.endEditing()
    }

    static func styleMarkdown(_ storage: NSTextStorage, zoom: CGFloat) {
        let source = storage.string
        if source.utf8.count > maxLiveStyledBytes {
            stylePlainText(storage, zoom: zoom)
            return
        }
        let ns = source as NSString
        let fullRange = NSRange(location: 0, length: ns.length)

        let baseAttrs = baseTypingAttributes(formatted: true, zoom: zoom)
        let bodyFont = baseAttrs[.font] as! NSFont
        let monoFont = NSFont.monospacedSystemFont(ofSize: scaled(12, zoom: zoom), weight: .regular)
        let smallMonoFont = NSFont.monospacedSystemFont(ofSize: scaled(11.5, zoom: zoom), weight: .regular)
        let syntaxColor = NSColor.tertiaryLabelColor
        let codeBG = NSColor.quaternaryLabelColor.withAlphaComponent(0.18)
        let inlineCodeBG = NSColor.quaternaryLabelColor.withAlphaComponent(0.22)
        let fontManager = NSFontManager.shared

        storage.beginEditing()
        storage.setAttributes(baseAttrs, range: fullRange)

        // Walk line by line using UTF-16 ranges so every range maps directly to NSTextStorage.
        var lineRanges: [NSRange] = []
        var cursor = 0
        while cursor < ns.length {
            let r = ns.lineRange(for: NSRange(location: cursor, length: 0))
            lineRanges.append(r)
            cursor = NSMaxRange(r)
        }

        var lineIdx = 0
        var inCodeFence = false
        var activeFence = ""

        // Leading YAML frontmatter (`---` ... `---`).
        if let firstRange = lineRanges.first,
           ns.substring(with: firstRange).trimmingCharacters(in: .whitespacesAndNewlines) == "---" {
            let limit = min(lineRanges.count, 200)
            if let closing = (1..<limit).first(where: {
                let t = ns.substring(with: lineRanges[$0]).trimmingCharacters(in: .whitespacesAndNewlines)
                return t == "---" || t == "..."
            }) {
                let fmRange = NSRange(
                    location: lineRanges[0].location,
                    length: NSMaxRange(lineRanges[closing]) - lineRanges[0].location
                )
                let style = NSMutableParagraphStyle()
                style.lineSpacing = 2.5 * zoom
                style.firstLineHeadIndent = 10 * zoom
                style.headIndent = 10 * zoom
                storage.addAttributes([
                    .font: smallMonoFont,
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .backgroundColor: codeBG,
                    .paragraphStyle: style
                ], range: fmRange)
                lineIdx = closing + 1
            }
        }

        while lineIdx < lineRanges.count {
            let lineRange = lineRanges[lineIdx]
            let lineText = ns.substring(with: lineRange)
            let trimmed = lineText.trimmingCharacters(in: .whitespacesAndNewlines)

            // Fenced code blocks
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let fence = String(trimmed.prefix(3))
                let style = NSMutableParagraphStyle()
                style.lineSpacing = 3 * zoom
                style.firstLineHeadIndent = 10 * zoom
                style.headIndent = 10 * zoom
                storage.addAttributes([
                    .font: monoFont,
                    .foregroundColor: syntaxColor,
                    .backgroundColor: codeBG,
                    .paragraphStyle: style
                ], range: lineRange)
                if !inCodeFence {
                    inCodeFence = true
                    activeFence = fence
                } else if fence == activeFence {
                    inCodeFence = false
                    activeFence = ""
                }
                lineIdx += 1
                continue
            }

            if inCodeFence {
                let style = NSMutableParagraphStyle()
                style.lineSpacing = 3 * zoom
                style.firstLineHeadIndent = 10 * zoom
                style.headIndent = 10 * zoom
                storage.addAttributes([
                    .font: monoFont,
                    .foregroundColor: NSColor.labelColor,
                    .backgroundColor: codeBG,
                    .paragraphStyle: style
                ], range: lineRange)
                lineIdx += 1
                continue
            }

            if trimmed.isEmpty {
                lineIdx += 1
                continue
            }

            // Horizontal rule
            let strippedRule = trimmed.replacingOccurrences(of: " ", with: "")
            if strippedRule.count >= 3 && (strippedRule.allSatisfy({ $0 == "-" }) || strippedRule.allSatisfy({ $0 == "*" }) || strippedRule.allSatisfy({ $0 == "_" })) {
                storage.addAttribute(.foregroundColor, value: syntaxColor, range: lineRange)
                lineIdx += 1
                continue
            }

            // ATX Heading
            if let hashes = headingLevel(lineText) {
                let size: CGFloat
                let weight: NSFont.Weight
                let color: NSColor
                switch hashes {
                case 1: size = scaled(21, zoom: zoom); weight = .bold; color = .labelColor
                case 2: size = scaled(17.5, zoom: zoom); weight = .bold; color = .labelColor
                case 3: size = scaled(15, zoom: zoom); weight = .semibold; color = .labelColor
                case 4: size = scaled(13.5, zoom: zoom); weight = .semibold; color = .labelColor
                default: size = scaled(13, zoom: zoom); weight = .semibold; color = .secondaryLabelColor
                }
                let headingFont = NSFont.systemFont(ofSize: size, weight: weight)
                let style = NSMutableParagraphStyle()
                style.lineSpacing = 3 * zoom
                style.paragraphSpacingBefore = (lineIdx == 0 ? 0 : 8) * zoom
                style.paragraphSpacing = 4 * zoom
                storage.addAttributes([
                    .font: headingFont,
                    .foregroundColor: color,
                    .paragraphStyle: style
                ], range: lineRange)
                // Dim leading `# ` syntax
                let prefixLen = min(hashes + 1, lineRange.length)
                storage.addAttribute(.foregroundColor, value: syntaxColor, range: NSRange(location: lineRange.location, length: prefixLen))
                applyInlineStyles(to: storage, ns: ns, range: lineRange, baseFont: headingFont, monoSize: max(10, size - 1), syntaxColor: syntaxColor, codeBG: inlineCodeBG, fontManager: fontManager)
                lineIdx += 1
                continue
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                let style = NSMutableParagraphStyle()
                style.lineSpacing = 3.5 * zoom
                style.firstLineHeadIndent = 12 * zoom
                style.headIndent = 18 * zoom
                storage.addAttributes([
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .paragraphStyle: style
                ], range: lineRange)
                if let gtOffset = lineText.firstIndex(of: ">") {
                    let utf16Offset = lineText.utf16.distance(from: lineText.startIndex, to: gtOffset)
                    if utf16Offset < lineRange.length {
                        storage.addAttribute(.foregroundColor, value: syntaxColor, range: NSRange(location: lineRange.location + utf16Offset, length: 1))
                    }
                }
                applyInlineStyles(to: storage, ns: ns, range: lineRange, baseFont: bodyFont, monoSize: scaled(12, zoom: zoom), syntaxColor: syntaxColor, codeBG: inlineCodeBG, fontManager: fontManager)
                lineIdx += 1
                continue
            }

            // Markdown table lines
            if trimmed.hasPrefix("|") && trimmed.filter({ $0 == "|" }).count >= 2 {
                storage.addAttribute(.font, value: monoFont, range: lineRange)
                lineIdx += 1
                continue
            }

            // List markers (dim marker, keep body styled)
            if let markerLen = listMarkerUTF16Length(lineText), markerLen <= lineRange.length {
                storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: NSRange(location: lineRange.location, length: markerLen))
            }

            applyInlineStyles(to: storage, ns: ns, range: lineRange, baseFont: bodyFont, monoSize: scaled(12, zoom: zoom), syntaxColor: syntaxColor, codeBG: inlineCodeBG, fontManager: fontManager)
            lineIdx += 1
        }

        storage.endEditing()
    }

    private static func applyInlineStyles(
        to storage: NSTextStorage,
        ns: NSString,
        range: NSRange,
        baseFont: NSFont,
        monoSize: CGFloat,
        syntaxColor: NSColor,
        codeBG: NSColor,
        fontManager: NSFontManager
    ) {
        let codeFont = NSFont.monospacedSystemFont(ofSize: monoSize, weight: .regular)
        let boldFont = fontManager.convert(baseFont, toHaveTrait: .boldFontMask)
        let italicFont = fontManager.convert(baseFont, toHaveTrait: .italicFontMask)
        let boldItalicFont = fontManager.convert(boldFont, toHaveTrait: .italicFontMask)

        // Track inline code spans so bold/italic/link regexes don't style inside backticks.
        var codeSpans: [NSRange] = []
        for match in inlineCodeRegex.matches(in: ns as String, range: range) {
            codeSpans.append(match.range)
            let delimLen = match.range(at: 1).length
            storage.addAttributes([.font: codeFont, .backgroundColor: codeBG], range: match.range)
            storage.addAttribute(.foregroundColor, value: syntaxColor, range: NSRange(location: match.range.location, length: delimLen))
            storage.addAttribute(.foregroundColor, value: syntaxColor, range: NSRange(location: NSMaxRange(match.range) - delimLen, length: delimLen))
        }

        func overlapsCode(_ r: NSRange) -> Bool {
            codeSpans.contains { NSIntersectionRange($0, r).length > 0 }
        }

        for match in boldItalicRegex.matches(in: ns as String, range: range) where !overlapsCode(match.range) {
            let d = match.range(at: 1).length
            storage.addAttribute(.font, value: boldItalicFont, range: match.range)
            storage.addAttribute(.foregroundColor, value: syntaxColor, range: NSRange(location: match.range.location, length: d))
            storage.addAttribute(.foregroundColor, value: syntaxColor, range: NSRange(location: NSMaxRange(match.range) - d, length: d))
        }

        for match in boldRegex.matches(in: ns as String, range: range) where !overlapsCode(match.range) {
            let d = match.range(at: 1).length
            storage.addAttribute(.font, value: boldFont, range: match.range)
            storage.addAttribute(.foregroundColor, value: syntaxColor, range: NSRange(location: match.range.location, length: d))
            storage.addAttribute(.foregroundColor, value: syntaxColor, range: NSRange(location: NSMaxRange(match.range) - d, length: d))
        }

        for match in italicRegex.matches(in: ns as String, range: range) where !overlapsCode(match.range) {
            storage.addAttribute(.font, value: italicFont, range: match.range)
            storage.addAttribute(.foregroundColor, value: syntaxColor, range: NSRange(location: match.range.location, length: 1))
            storage.addAttribute(.foregroundColor, value: syntaxColor, range: NSRange(location: NSMaxRange(match.range) - 1, length: 1))
        }

        for match in strikeRegex.matches(in: ns as String, range: range) where !overlapsCode(match.range) {
            storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: match.range(at: 2))
            storage.addAttribute(.foregroundColor, value: syntaxColor, range: NSRange(location: match.range.location, length: 2))
            storage.addAttribute(.foregroundColor, value: syntaxColor, range: NSRange(location: NSMaxRange(match.range) - 2, length: 2))
        }

        for match in linkRegex.matches(in: ns as String, range: range) where !overlapsCode(match.range) {
            // Do not attach `.link` while editing so clicking places the caret instead of opening Safari.
            storage.addAttribute(.foregroundColor, value: syntaxColor, range: match.range(at: 1))
            storage.addAttributes([
                .foregroundColor: NSColor.linkColor,
                .underlineStyle: NSUnderlineStyle.single.rawValue
            ], range: match.range(at: 2))
            storage.addAttribute(.foregroundColor, value: syntaxColor, range: match.range(at: 3))
            storage.addAttributes([
                .foregroundColor: syntaxColor,
                .font: NSFont.monospacedSystemFont(ofSize: max(10, monoSize - 1), weight: .regular)
            ], range: match.range(at: 4))
            storage.addAttribute(.foregroundColor, value: syntaxColor, range: match.range(at: 5))
        }
    }

    private static func headingLevel(_ line: String) -> Int? {
        var hashes = 0
        for ch in line {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard (1...6).contains(hashes) else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.first == " " || rest.first == "\t" else { return nil }
        return hashes
    }

    private static func listMarkerUTF16Length(_ line: String) -> Int? {
        var idx = line.startIndex
        while idx < line.endIndex && (line[idx] == " " || line[idx] == "\t") { idx = line.index(after: idx) }
        let rest = line[idx...]
        if rest.hasPrefix("- [ ] ") || rest.hasPrefix("- [x] ") || rest.hasPrefix("- [X] ") {
            return line.utf16.distance(from: line.startIndex, to: idx) + 6
        }
        if rest.hasPrefix("- ") || rest.hasPrefix("* ") || rest.hasPrefix("+ ") {
            return line.utf16.distance(from: line.startIndex, to: idx) + 2
        }
        var digitsEnd = rest.startIndex
        while digitsEnd < rest.endIndex && rest[digitsEnd].isNumber { digitsEnd = rest.index(after: digitsEnd) }
        if digitsEnd > rest.startIndex && digitsEnd < rest.endIndex && (rest[digitsEnd] == "." || rest[digitsEnd] == ")") {
            let after = rest.index(after: digitsEnd)
            if after < rest.endIndex && (rest[after] == " " || rest[after] == "\t") {
                return line.utf16.distance(from: line.startIndex, to: rest.index(after: after))
            }
        }
        return nil
    }
}

/// Compact native Markdown formatting bar shown at the top of Quick Look when editing in Formatted mode.
struct QuickLookMarkdownToolbar: View {
    let onAction: (MarkdownFormatAction) -> Void

    var body: some View {
        HStack(spacing: zoomed(4)) {
            Group {
                textButton("H1", help: "Heading 1") { onAction(.heading(1)) }
                textButton("H2", help: "Heading 2") { onAction(.heading(2)) }
                textButton("H3", help: "Heading 3") { onAction(.heading(3)) }
            }
            toolbarDivider
            Group {
                iconButton("bold", help: "Bold (⌘B)") { onAction(.bold) }
                iconButton("italic", help: "Italic (⌘I)") { onAction(.italic) }
                iconButton("strikethrough", help: "Strikethrough (⇧⌘X)") { onAction(.strikethrough) }
                iconButton("chevron.left.forwardslash.chevron.right", help: "Inline Code (⌘E)") { onAction(.inlineCode) }
            }
            toolbarDivider
            Group {
                iconButton("list.bullet", help: "Bullet List") { onAction(.bulletList) }
                iconButton("list.number", help: "Numbered List") { onAction(.numberedList) }
                iconButton("checklist", help: "Checklist") { onAction(.checklist) }
                iconButton("text.quote", help: "Blockquote") { onAction(.blockquote) }
                iconButton("curlybraces", help: "Code Block") { onAction(.codeBlock) }
            }
            toolbarDivider
            Group {
                iconButton("link", help: "Insert Link (⌘K)") { onAction(.link) }
                iconButton("minus", help: "Horizontal Rule") { onAction(.horizontalRule) }
            }
            Spacer()
        }
        .padding(.horizontal, zoomed(12))
        .padding(.vertical, zoomed(6))
        .background(.bar)
    }

    private var toolbarDivider: some View {
        Divider()
            .frame(height: zoomed(16))
            .padding(.horizontal, zoomed(4))
    }

    private func iconButton(_ systemImage: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.ui(12, weight: .medium))
                .frame(width: zoomed(26), height: zoomed(22))
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
    }

    private func textButton(_ label: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.ui(11.5, weight: .semibold))
                .frame(minWidth: zoomed(26), minHeight: zoomed(22))
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
    }
}
