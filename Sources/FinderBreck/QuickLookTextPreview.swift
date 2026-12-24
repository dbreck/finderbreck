import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum QuickLookTextKind: Sendable, Equatable {
    case markdown
    case plainText
}

struct QuickLookTextDocument: Sendable, Equatable {
    static let defaultMaxBytes = 2 * 1024 * 1024
    static let maxFormattedMarkdownBytes = 512 * 1024

    let url: URL
    let text: String
    let kind: QuickLookTextKind
    let truncated: Bool
    let totalBytes: Int64

    var isMarkdown: Bool { kind == .markdown }
    var canFormatMarkdown: Bool { isMarkdown && text.utf8.count <= Self.maxFormattedMarkdownBytes }

    private static let excludedExtensions: Set<String> = [
        "html", "htm", "xhtml", "svg", "webarchive", "rtf",
        "pdf", "eps", "ps",
        "doc", "docx", "xls", "xlsx", "ppt", "pptx",
        "odt", "ods", "odp", "pages", "numbers", "key", "epub"
    ]

    private static let markdownExtensions: Set<String> = [
        "md", "markdown", "mdown", "mkd", "mdx"
    ]

    private static let textExtensions: Set<String> = [
        "txt", "text", "log", "csv", "tsv", "rst", "org", "tex", "bib", "ics", "vcf", "diff", "patch",
        "json", "jsonc", "jsonl", "ndjson", "yaml", "yml", "toml", "ini", "cfg", "conf", "env",
        "properties", "dotenv", "editorconfig", "gitignore", "gitattributes", "gitmodules",
        "dockerignore", "npmrc", "nvmrc", "eslintrc", "prettierrc", "htaccess", "lock", "resolved",
        "swift", "m", "mm", "h", "c", "cc", "cpp", "cxx", "hpp", "rs", "go", "py", "rb", "php",
        "js", "mjs", "cjs", "jsx", "ts", "mts", "cts", "tsx", "css", "scss", "sass", "less",
        "xml", "xsl", "xsd", "plist", "sql", "graphql", "gql",
        "sh", "bash", "zsh", "fish", "ksh", "awk", "sed", "pl", "lua", "r",
        "java", "kt", "kts", "scala", "cs", "fs", "vb", "dart", "ex", "exs", "erl", "hs", "ml", "clj", "lisp", "el", "vim",
        "dockerfile", "makefile", "cmake", "gradle", "podspec", "pbxproj", "xcconfig", "entitlements", "strings",
        "metal", "glsl", "wgsl", "tf", "tfvars", "hcl", "nix", "proto", "prisma", "vue", "svelte", "astro"
    ]

    private static let textFileNames: Set<String> = [
        "readme", "license", "licence", "changelog", "authors", "contributing",
        "makefile", "dockerfile", "procfile", "gemfile", "podfile", "brewfile", "caddyfile", "vagrantfile", "justfile", "rakefile",
        ".gitignore", ".gitattributes", ".gitmodules", ".dockerignore", ".editorconfig",
        ".env", ".zshrc", ".bashrc", ".zprofile", ".bash_profile", ".profile",
        ".npmrc", ".nvmrc", ".prettierrc", ".eslintrc", ".htaccess", ".stignore"
    ]

    static func previewKind(for url: URL) -> QuickLookTextKind? {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .contentTypeKey]) else { return nil }
        if values.isDirectory == true || values.isPackage == true { return nil }

        let ext = url.pathExtension.lowercased()
        let name = url.lastPathComponent.lowercased()

        if excludedExtensions.contains(ext) { return nil }
        if markdownExtensions.contains(ext) { return .markdown }
        if textExtensions.contains(ext) { return .plainText }
        if textFileNames.contains(name) || name.hasPrefix(".env.") { return .plainText }

        if let contentType = values.contentType {
            if contentType.conforms(to: .html) || contentType.conforms(to: .svg) || contentType.conforms(to: .rtf) {
                return nil
            }
            if contentType.conforms(to: .plainText) || contentType.conforms(to: .sourceCode) {
                return .plainText
            }
        }
        return nil
    }

    static func load(_ url: URL, maxBytes: Int = defaultMaxBytes) -> QuickLookTextDocument? {
        guard let kind = previewKind(for: url) else { return nil }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        let totalBytes = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard let raw = try? handle.read(upToCount: maxBytes + 1) else { return nil }
        let truncated = raw.count > maxBytes
        let slice = truncated ? raw.prefix(maxBytes) : raw[...]
        let data = Data(slice)

        guard let decoded = decodeText(data, truncated: truncated) else { return nil }
        let normalized = decoded.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return QuickLookTextDocument(
            url: url,
            text: normalized,
            kind: kind,
            truncated: truncated,
            totalBytes: max(totalBytes, Int64(data.count))
        )
    }

    private static func decodeText(_ data: Data, truncated: Bool) -> String? {
        if data.isEmpty { return "" }
        // Handle UTF-16 BOM explicitly before rejecting NUL bytes.
        if data.count >= 2 && ((data[0] == 0xFF && data[1] == 0xFE) || (data[0] == 0xFE && data[1] == 0xFF)) {
            return String(data: data, encoding: .utf16)
        }
        // Reject binary payloads (for example, binary .plist files).
        if data.prefix(8192).contains(0) { return nil }

        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        // If truncated mid-UTF-8 codepoint, trim up to 3 trailing bytes and retry.
        if truncated {
            for trim in 1...min(3, data.count) {
                if let utf8 = String(data: data.dropLast(trim), encoding: .utf8) { return utf8 }
            }
        }
        return String(data: data, encoding: .isoLatin1)
    }
}

@MainActor enum QuickLookTextFormatter {
    static func attributedString(for document: QuickLookTextDocument, formatted: Bool, zoom: CGFloat) -> NSAttributedString {
        if formatted && document.canFormatMarkdown {
            return renderMarkdown(document.text, zoom: zoom)
        }
        return renderPlainText(document.text, zoom: zoom)
    }

    private static func scaled(_ size: CGFloat, zoom: CGFloat) -> CGFloat {
        (size * zoom * 2).rounded() / 2
    }

    private static func renderPlainText(_ text: String, zoom: CGFloat) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3.5 * zoom
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: scaled(12.5, zoom: zoom), weight: .regular),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ]
        return NSAttributedString(string: text, attributes: attrs)
    }

    private static func renderMarkdown(_ source: String, zoom: CGFloat) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var i = 0

        let bodySize = scaled(13.5, zoom: zoom)
        let bodyFont = NSFont.systemFont(ofSize: bodySize, weight: .regular)
        let monoFont = NSFont.monospacedSystemFont(ofSize: scaled(12, zoom: zoom), weight: .regular)
        let codeBlockBG = NSColor.quaternaryLabelColor.withAlphaComponent(0.18)

        func appendNewlineIfNeeded() {
            if result.length > 0 {
                result.append(NSAttributedString(string: "\n"))
            }
        }

        // Optional leading YAML frontmatter (`---` ... `---`).
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---" {
            let searchEnd = min(lines.count, 200)
            if let closing = (1..<searchEnd).first(where: {
                let t = lines[$0].trimmingCharacters(in: .whitespaces)
                return t == "---" || t == "..."
            }) {
                let fmText = lines[0...closing].joined(separator: "\n")
                let style = NSMutableParagraphStyle()
                style.lineSpacing = 2.5 * zoom
                style.paragraphSpacing = 12 * zoom
                style.firstLineHeadIndent = 10 * zoom
                style.headIndent = 10 * zoom
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedSystemFont(ofSize: scaled(11.5, zoom: zoom), weight: .regular),
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .backgroundColor: codeBlockBG,
                    .paragraphStyle: style
                ]
                result.append(NSAttributedString(string: fmText, attributes: attrs))
                i = closing + 1
                while i < lines.count && lines[i].trimmingCharacters(in: .whitespaces).isEmpty { i += 1 }
            }
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                i += 1
                continue
            }

            // Fenced code block (``` or ~~~)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let fence = String(trimmed.prefix(3))
                var codeLines: [String] = []
                i += 1
                while i < lines.count {
                    if lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                        i += 1
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                appendNewlineIfNeeded()
                let style = NSMutableParagraphStyle()
                style.lineSpacing = 3 * zoom
                style.paragraphSpacingBefore = 4 * zoom
                style.paragraphSpacing = 10 * zoom
                style.firstLineHeadIndent = 12 * zoom
                style.headIndent = 12 * zoom
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: monoFont,
                    .foregroundColor: NSColor.labelColor,
                    .backgroundColor: codeBlockBG,
                    .paragraphStyle: style
                ]
                result.append(NSAttributedString(string: codeLines.joined(separator: "\n"), attributes: attrs))
                continue
            }

            // Horizontal rule
            if isHorizontalRule(trimmed) {
                appendNewlineIfNeeded()
                let style = NSMutableParagraphStyle()
                style.paragraphSpacingBefore = 6 * zoom
                style.paragraphSpacing = 10 * zoom
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: scaled(11, zoom: zoom), weight: .regular),
                    .foregroundColor: NSColor.separatorColor,
                    .paragraphStyle: style
                ]
                result.append(NSAttributedString(string: String(repeating: "─", count: 48), attributes: attrs))
                i += 1
                continue
            }

            // ATX Heading (# .. ######)
            if let (level, headingText) = parseHeading(trimmed) {
                appendNewlineIfNeeded()
                let size: CGFloat
                let weight: NSFont.Weight
                let color: NSColor
                switch level {
                case 1: size = scaled(21, zoom: zoom); weight = .bold; color = .labelColor
                case 2: size = scaled(17.5, zoom: zoom); weight = .bold; color = .labelColor
                case 3: size = scaled(15, zoom: zoom); weight = .semibold; color = .labelColor
                case 4: size = scaled(13.5, zoom: zoom); weight = .semibold; color = .labelColor
                default: size = scaled(13, zoom: zoom); weight = .semibold; color = .secondaryLabelColor
                }
                let style = NSMutableParagraphStyle()
                style.paragraphSpacingBefore = (result.length == 0 ? 0 : (level <= 2 ? 14 : 10)) * zoom
                style.paragraphSpacing = 6 * zoom
                style.lineSpacing = 2.5 * zoom
                let headingFont = NSFont.systemFont(ofSize: size, weight: weight)
                result.append(renderInline(headingText, baseFont: headingFont, color: color, paragraphStyle: style, zoom: zoom))
                i += 1
                continue
            }

            // Blockquote (> ...)
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count {
                    let qt = lines[i].trimmingCharacters(in: .whitespaces)
                    guard qt.hasPrefix(">") else { break }
                    var content = String(qt.dropFirst())
                    if content.hasPrefix(" ") { content.removeFirst() }
                    quoteLines.append(content)
                    i += 1
                }
                appendNewlineIfNeeded()
                let style = NSMutableParagraphStyle()
                style.lineSpacing = 3.5 * zoom
                style.paragraphSpacingBefore = 2 * zoom
                style.paragraphSpacing = 8 * zoom
                style.firstLineHeadIndent = 10 * zoom
                style.headIndent = 22 * zoom
                let prefix = NSAttributedString(string: "│ ", attributes: [
                    .font: bodyFont,
                    .foregroundColor: NSColor.tertiaryLabelColor,
                    .paragraphStyle: style
                ])
                let body = renderInline(quoteLines.joined(separator: "\n"), baseFont: bodyFont, color: .secondaryLabelColor, paragraphStyle: style, zoom: zoom)
                result.append(prefix)
                result.append(body)
                continue
            }

            // Markdown table block (preserve alignment in monospace)
            if isTableStart(lines: lines, at: i) {
                var tableLines: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard !t.isEmpty && t.contains("|") else { break }
                    tableLines.append(lines[i])
                    i += 1
                }
                appendNewlineIfNeeded()
                let style = NSMutableParagraphStyle()
                style.lineSpacing = 3 * zoom
                style.paragraphSpacingBefore = 4 * zoom
                style.paragraphSpacing = 10 * zoom
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: monoFont,
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: style
                ]
                result.append(NSAttributedString(string: tableLines.joined(separator: "\n"), attributes: attrs))
                continue
            }

            // List item (- / * / + / 1.)
            if let listItem = parseListItem(line) {
                appendNewlineIfNeeded()
                let baseIndent = CGFloat(listItem.indentLevel) * 18 * zoom
                let style = NSMutableParagraphStyle()
                style.lineSpacing = 3.5 * zoom
                style.paragraphSpacing = 4 * zoom
                style.firstLineHeadIndent = 8 * zoom + baseIndent
                style.headIndent = 24 * zoom + baseIndent
                let marker = NSAttributedString(string: listItem.marker, attributes: [
                    .font: bodyFont,
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .paragraphStyle: style
                ])
                result.append(marker)
                result.append(renderInline(listItem.body, baseFont: bodyFont, color: .labelColor, paragraphStyle: style, zoom: zoom))
                i += 1
                continue
            }

            // Regular paragraph (collect consecutive non-block lines)
            var paragraphLines: [String] = [line]
            i += 1
            while i < lines.count {
                let next = lines[i]
                let nextTrimmed = next.trimmingCharacters(in: .whitespaces)
                if nextTrimmed.isEmpty
                    || nextTrimmed.hasPrefix("```")
                    || nextTrimmed.hasPrefix("~~~")
                    || nextTrimmed.hasPrefix(">")
                    || isHorizontalRule(nextTrimmed)
                    || parseHeading(nextTrimmed) != nil
                    || parseListItem(next) != nil
                    || isTableStart(lines: lines, at: i) {
                    break
                }
                paragraphLines.append(next)
                i += 1
            }
            appendNewlineIfNeeded()
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 4 * zoom
            style.paragraphSpacing = 9 * zoom
            result.append(renderInline(paragraphLines.joined(separator: "\n"), baseFont: bodyFont, color: .labelColor, paragraphStyle: style, zoom: zoom))
        }

        return result
    }

    private static func renderInline(
        _ text: String,
        baseFont: NSFont,
        color: NSColor,
        paragraphStyle: NSParagraphStyle,
        zoom: CGFloat
    ) -> NSAttributedString {
        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: color,
            .paragraphStyle: paragraphStyle
        ]
        guard let parsed = try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else {
            return NSAttributedString(string: text, attributes: baseAttrs)
        }

        let output = NSMutableAttributedString()
        let codeFont = NSFont.monospacedSystemFont(ofSize: max(10, baseFont.pointSize - 1), weight: .regular)
        let codeBG = NSColor.quaternaryLabelColor.withAlphaComponent(0.22)
        let fontManager = NSFontManager.shared

        for run in parsed.runs {
            let chunk = String(parsed[run.range].characters)
            var attrs = baseAttrs
            var font = baseFont

            if let intent = run.inlinePresentationIntent {
                if intent.contains(.code) {
                    font = codeFont
                    attrs[.backgroundColor] = codeBG
                } else {
                    if intent.contains(.stronglyEmphasized) {
                        font = fontManager.convert(font, toHaveTrait: .boldFontMask)
                    }
                    if intent.contains(.emphasized) {
                        font = fontManager.convert(font, toHaveTrait: .italicFontMask)
                    }
                }
                if intent.contains(.strikethrough) {
                    attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                }
            }
            if let link = run.link {
                if link.scheme != nil {
                    attrs[.link] = link
                }
                attrs[.foregroundColor] = NSColor.linkColor
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
            attrs[.font] = font
            output.append(NSAttributedString(string: chunk, attributes: attrs))
        }
        return output
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        let stripped = trimmed.replacingOccurrences(of: " ", with: "")
        guard stripped.count >= 3 else { return false }
        return stripped.allSatisfy { $0 == "-" } || stripped.allSatisfy { $0 == "*" } || stripped.allSatisfy { $0 == "_" }
    }

    private static func parseHeading(_ trimmed: String) -> (Int, String)? {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard (1...6).contains(hashes) else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.first == " " || rest.first == "\t" else { return nil }
        return (hashes, rest.trimmingCharacters(in: .whitespaces))
    }

    private struct ListItem {
        let indentLevel: Int
        let marker: String
        let body: String
    }

    private static func parseListItem(_ line: String) -> ListItem? {
        var spaces = 0
        var idx = line.startIndex
        while idx < line.endIndex {
            if line[idx] == " " { spaces += 1 }
            else if line[idx] == "\t" { spaces += 4 }
            else { break }
            idx = line.index(after: idx)
        }
        let rest = line[idx...]
        let level = min(6, spaces / 2)

        // Unordered bullet (- / * / +) including checkboxes
        if let first = rest.first, first == "-" || first == "*" || first == "+" {
            let afterMarker = rest.dropFirst()
            if afterMarker.first == " " || afterMarker.first == "\t" {
                let body = String(afterMarker.dropFirst())
                if body.hasPrefix("[ ] ") {
                    return ListItem(indentLevel: level, marker: "☐ ", body: String(body.dropFirst(4)))
                }
                if body.hasPrefix("[x] ") || body.hasPrefix("[X] ") {
                    return ListItem(indentLevel: level, marker: "☑ ", body: String(body.dropFirst(4)))
                }
                return ListItem(indentLevel: level, marker: "• ", body: body)
            }
        }

        // Ordered list (digits followed by . or ) and space)
        var digitsEnd = rest.startIndex
        while digitsEnd < rest.endIndex && rest[digitsEnd].isNumber {
            digitsEnd = rest.index(after: digitsEnd)
        }
        if digitsEnd > rest.startIndex && digitsEnd < rest.endIndex {
            let delim = rest[digitsEnd]
            if delim == "." || delim == ")" {
                let afterDelim = rest.index(after: digitsEnd)
                if afterDelim < rest.endIndex && (rest[afterDelim] == " " || rest[afterDelim] == "\t") {
                    let num = rest[rest.startIndex...digitsEnd]
                    let body = String(rest[rest.index(after: afterDelim)...])
                    return ListItem(indentLevel: level, marker: "\(num) ", body: body)
                }
            }
        }
        return nil
    }

    private static func isTableStart(lines: [String], at index: Int) -> Bool {
        guard index + 1 < lines.count else { return false }
        let header = lines[index].trimmingCharacters(in: .whitespaces)
        let separator = lines[index + 1].trimmingCharacters(in: .whitespaces)
        guard header.contains("|"), separator.contains("|"), separator.contains("-") else { return false }
        let allowed = CharacterSet(charactersIn: "|-: \t")
        return separator.unicodeScalars.allSatisfy { allowed.contains($0) }
    }
}

/// Read-only selectable (and optionally editable) text view for Quick Look previews. Always copies/pastes clean plain text.
final class QuickLookTextView: NSTextView {
    var isMarkdownFormattedEditing = false
    var onMarkdownAction: ((MarkdownFormatAction) -> Void)?

    var hasSelectedText: Bool {
        selectedRanges.contains { $0.rangeValue.length > 0 }
    }

    override func copy(_ sender: Any?) {
        let ranges = selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
        guard !ranges.isEmpty else { return }
        let ns = string as NSString
        let copied = ranges.compactMap { range -> String? in
            guard NSMaxRange(range) <= ns.length else { return nil }
            return ns.substring(with: range)
        }.joined(separator: "\n")
        guard !copied.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(copied, forType: .string)
    }

    override func paste(_ sender: Any?) {
        guard isEditable else { return }
        pasteAsPlainText(sender)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isEditable, isMarkdownFormattedEditing, window?.firstResponder === self {
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let key = event.charactersIgnoringModifiers?.lowercased()
            if flags == .command {
                switch key {
                case "b": applyMarkdownAction(.bold); return true
                case "i": applyMarkdownAction(.italic); return true
                case "e": applyMarkdownAction(.inlineCode); return true
                default: break
                }
            } else if flags == [.command, .shift], key == "x" {
                applyMarkdownAction(.strikethrough)
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    func applyMarkdownAction(_ action: MarkdownFormatAction) {
        guard isEditable else { return }
        let result = MarkdownEditTransform.apply(action, to: string, selection: selectedRange())
        guard shouldChangeText(in: result.replaceRange, replacementString: result.replacement) else { return }
        replaceCharacters(in: result.replaceRange, with: result.replacement)
        didChangeText()
        setSelectedRange(result.newSelection)
        scrollRangeToVisible(result.newSelection)
    }

    @discardableResult
    func copySelectionOrAll() -> Bool {
        if hasSelectedText {
            copy(nil)
            return true
        }
        guard !string.isEmpty else { return false }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(string, forType: .string)
        return true
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(copy(_:)) { return hasSelectedText }
        if item.action == #selector(selectAll(_:)) { return !string.isEmpty }
        return super.validateUserInterfaceItem(item)
    }
}

struct QuickLookTextScrollView: NSViewRepresentable {
    let document: QuickLookTextDocument
    let revision: Int
    let formatted: Bool
    let isEditing: Bool
    @Binding var draftText: String
    let zoom: CGFloat
    let onRegister: (QuickLookTextView?) -> Void

    struct RenderKey: Equatable {
        let url: URL
        let revision: Int
        let formatted: Bool
        let isEditing: Bool
        let zoom: CGFloat
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: QuickLookTextScrollView
        var lastKey: RenderKey?
        var lastURL: URL?
        var isUpdatingProgrammatically = false
        weak var textView: QuickLookTextView?

        init(_ parent: QuickLookTextScrollView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdatingProgrammatically, let textView else { return }
            parent.draftText = textView.string
            guard !textView.hasMarkedText() else { return }
            restyleLive(textView)
        }

        func restyleLive(_ textView: QuickLookTextView) {
            guard let storage = textView.textStorage else { return }
            let useFormatted = parent.formatted && parent.document.canFormatMarkdown
            if useFormatted {
                QuickLookLiveMarkdownStyler.styleMarkdown(storage, zoom: parent.zoom)
            } else {
                QuickLookLiveMarkdownStyler.stylePlainText(storage, zoom: parent.zoom)
            }
            textView.typingAttributes = QuickLookLiveMarkdownStyler.baseTypingAttributes(formatted: useFormatted, zoom: parent.zoom)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor
        scroll.borderType = .noBorder

        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 800, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)

        let textView = QuickLookTextView(frame: .zero, textContainer: container)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.textContainerInset = NSSize(width: 24, height: 20)
        textView.setAccessibilityLabel("Quick Look text preview")
        textView.delegate = context.coordinator

        scroll.documentView = textView
        context.coordinator.textView = textView
        onRegister(textView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = context.coordinator.textView else { return }
        onRegister(textView)

        let useFormattedMarkdown = formatted && document.canFormatMarkdown
        textView.isMarkdownFormattedEditing = isEditing && useFormattedMarkdown

        let key = RenderKey(url: document.url, revision: revision, formatted: formatted, isEditing: isEditing, zoom: zoom)
        guard context.coordinator.lastKey != key else { return }

        let previousKey = context.coordinator.lastKey
        let urlChanged = context.coordinator.lastURL != document.url
        let enteredEdit = isEditing && previousKey?.isEditing != true
        let switchedStyleWhileEditing = isEditing && previousKey?.isEditing == true && !urlChanged
        context.coordinator.lastKey = key
        context.coordinator.lastURL = document.url

        if scroll.contentSize.width > 0, abs(textView.frame.width - scroll.contentSize.width) > 1 {
            textView.frame.size.width = scroll.contentSize.width
        }

        context.coordinator.isUpdatingProgrammatically = true
        defer { context.coordinator.isUpdatingProgrammatically = false }

        textView.isEditable = isEditing

        if isEditing {
            if switchedStyleWhileEditing {
                // Keep exact buffer, undo stack, cursor, and scroll position when toggling Formatted <-> Raw while editing.
                context.coordinator.restyleLive(textView)
            } else {
                let savedScroll = scroll.contentView.bounds.origin
                textView.string = draftText
                context.coordinator.restyleLive(textView)
                textView.undoManager?.removeAllActions()
                if enteredEdit {
                    textView.setSelectedRange(NSRange(location: 0, length: 0))
                    scroll.contentView.scroll(to: savedScroll)
                    scroll.reflectScrolledClipView(scroll.contentView)
                    DispatchQueue.main.async {
                        textView.window?.makeFirstResponder(textView)
                    }
                }
            }
        } else {
            let attributed = QuickLookTextFormatter.attributedString(for: document, formatted: formatted, zoom: zoom)
            textView.textStorage?.setAttributedString(attributed)
            textView.undoManager?.removeAllActions()
            if urlChanged {
                textView.setSelectedRange(NSRange(location: 0, length: 0))
                scroll.contentView.scroll(to: .zero)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        if QuickLook.shared.activeTextView === coordinator.textView {
            QuickLook.shared.activeTextView = nil
        }
    }
}
