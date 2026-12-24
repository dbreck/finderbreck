import XCTest
import AppKit
@testable import FinderBreck

@MainActor
final class QuickLookTextPreviewTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FinderBreckQuickLookTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        QuickLook.shared.close()
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    private func write(_ name: String, _ text: String) throws -> URL {
        let url = tempDir.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func writeData(_ name: String, _ data: Data) throws -> URL {
        let url = tempDir.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func pump(_ seconds: TimeInterval = 0.25) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func testFileClassificationRoutesTextAndMarkdownButLeavesVisualFilesToQuickLook() throws {
        let md = try write("notes.md", "# Hello\n")
        let swift = try write("App.swift", "let x = 1\n")
        let json = try write("package.json", "{}\n")
        let envLocal = try write(".env.local", "KEY=value\n")
        let readme = try write("README", "Plain readme\n")
        let html = try write("index.html", "<h1>Hi</h1>")
        let svg = try write("icon.svg", "<svg></svg>")
        let pdf = try writeData("doc.pdf", Data("%PDF-1.4\n".utf8))
        let folder = tempDir.appendingPathComponent("Subfolder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        XCTAssertEqual(QuickLookTextDocument.previewKind(for: md), .markdown)
        XCTAssertEqual(QuickLookTextDocument.previewKind(for: swift), .plainText)
        XCTAssertEqual(QuickLookTextDocument.previewKind(for: json), .plainText)
        XCTAssertEqual(QuickLookTextDocument.previewKind(for: envLocal), .plainText)
        XCTAssertEqual(QuickLookTextDocument.previewKind(for: readme), .plainText)

        XCTAssertNil(QuickLookTextDocument.previewKind(for: html))
        XCTAssertNil(QuickLookTextDocument.previewKind(for: svg))
        XCTAssertNil(QuickLookTextDocument.previewKind(for: pdf))
        XCTAssertNil(QuickLookTextDocument.previewKind(for: folder))
    }

    func testLoadRejectsBinaryFilesAndHandlesMidUTF8Truncation() throws {
        // Binary plist contains NUL bytes and must fall back to system Quick Look.
        let binaryPlist = try writeData("Info.plist", Data([0x62, 0x70, 0x6C, 0x69, 0x73, 0x74, 0x30, 0x30, 0x00, 0x01]))
        XCTAssertNil(QuickLookTextDocument.load(binaryPlist))

        // Multi-byte UTF-8 characters split at maxBytes should still decode cleanly.
        let emoji = try write("emoji.md", "Hello 🚀🚀 world")
        let doc = try XCTUnwrap(QuickLookTextDocument.load(emoji, maxBytes: 8))
        XCTAssertTrue(doc.truncated)
        XCTAssertEqual(doc.text, "Hello ")
    }

    func testMarkdownFormatterHandlesFrontmatterHeadingsListsCodeAndRawMode() throws {
        let source = """
        ---
        title: Test Note
        tags: [swift]
        ---

        # Heading One

        A **bold** word, `inline()`, and [Clear pH](https://clearph.com).

        - First item
        - [x] Done item

        ```swift
        let answer = 42
        ```
        """
        let md = try write("sample.md", source)
        let doc = try XCTUnwrap(QuickLookTextDocument.load(md))

        let formatted = QuickLookTextFormatter.attributedString(for: doc, formatted: true, zoom: 1.0)
        XCTAssertTrue(formatted.string.contains("title: Test Note"))
        XCTAssertTrue(formatted.string.contains("Heading One"))
        XCTAssertTrue(formatted.string.contains("bold"))
        XCTAssertTrue(formatted.string.contains("• First item"))
        XCTAssertTrue(formatted.string.contains("☑ Done item"))
        XCTAssertTrue(formatted.string.contains("let answer = 42"))

        // Verify external link attribute is preserved while text stays selectable.
        let linkRange = (formatted.string as NSString).range(of: "Clear pH")
        XCTAssertNotEqual(linkRange.location, NSNotFound)
        let linkValue = formatted.attribute(.link, at: linkRange.location, effectiveRange: nil) as? URL
        XCTAssertEqual(linkValue?.absoluteString, "https://clearph.com")

        // Raw mode must keep the exact Markdown source verbatim.
        let raw = QuickLookTextFormatter.attributedString(for: doc, formatted: false, zoom: 1.0)
        XCTAssertEqual(raw.string, doc.text)
    }

    func testQuickLookPanelRendersSelectableMarkdownCopiesPlainTextAndDismissesOnSpace() throws {
        _ = NSApplication.shared
        let md = try write("preview.md", "# Title\n\nSelectable paragraph here.\n")
        QuickLook.shared.show([md])
        pump(0.4)

        XCTAssertTrue(QuickLook.shared.isVisible)
        let textView = try XCTUnwrap(QuickLook.shared.activeTextView, "Markdown preview should host QuickLookTextView")
        XCTAssertFalse(textView.isEditable, "Quick Look text preview must be read-only")
        XCTAssertTrue(textView.isSelectable, "Quick Look text preview must be selectable")

        let range = (textView.string as NSString).range(of: "Selectable paragraph")
        XCTAssertNotEqual(range.location, NSNotFound)

        // Select text and copy as plain text only (no RTF color leakage).
        textView.setSelectedRange(range)
        XCTAssertTrue(textView.hasSelectedText)
        let pb = NSPasteboard.general
        pb.clearContents()
        textView.copy(nil)
        XCTAssertEqual(pb.string(forType: .string), "Selectable paragraph")
        XCTAssertNil(pb.data(forType: .rtf), "Quick Look copy should write clean plain text without RTF styles")

        // Select All should select the whole text view even when called via QuickLook helper.
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        if QuickLook.shared.isKeyWindow {
            XCTAssertTrue(QuickLook.shared.selectAllText())
            XCTAssertEqual(textView.selectedRange().length, (textView.string as NSString).length)
        } else {
            textView.selectAll(nil)
            XCTAssertEqual(textView.selectedRange().length, (textView.string as NSString).length)
        }

        // Pressing Spacebar while the read-only text view is first responder must still dismiss Quick Look.
        textView.window?.makeFirstResponder(textView)
        if let spaceEvent = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: textView.window?.windowNumber ?? 0,
            context: nil,
            characters: " ",
            charactersIgnoringModifiers: " ",
            isARepeat: false,
            keyCode: 49
        ) {
            textView.window?.sendEvent(spaceEvent)
        }
        pump(0.1)
        XCTAssertFalse(QuickLook.shared.isVisible, "Spacebar must dismiss Quick Look even when text preview has focus")
    }

    func testMarkdownEditTransformsWrapToggleListsHeadingsAndLinks() {
        func apply(_ action: MarkdownFormatAction, _ text: String, _ sel: NSRange) -> (String, NSRange) {
            let res = MarkdownEditTransform.apply(action, to: text, selection: sel)
            let updated = (text as NSString).replacingCharacters(in: res.replaceRange, with: res.replacement)
            return (updated, res.newSelection)
        }

        // Bold wrap & toggle off
        let (bolded, boldSel) = apply(.bold, "hello world", NSRange(location: 6, length: 5))
        XCTAssertEqual(bolded, "hello **world**")
        XCTAssertEqual((bolded as NSString).substring(with: boldSel), "world")
        let (unbolded, unboldSel) = apply(.bold, bolded, boldSel)
        XCTAssertEqual(unbolded, "hello world")
        XCTAssertEqual((unbolded as NSString).substring(with: unboldSel), "world")

        // Italic does not misread **bold** as italic
        let (boldItalic, biSel) = apply(.italic, "hello **world**", NSRange(location: 8, length: 5))
        XCTAssertEqual(boldItalic, "hello ***world***")
        let (backToBold, _) = apply(.italic, boldItalic, biSel)
        XCTAssertEqual(backToBold, "hello **world**")

        // Heading set, switch level, toggle off
        let (h2, _) = apply(.heading(2), "Section Title", NSRange(location: 0, length: 0))
        XCTAssertEqual(h2, "## Section Title")
        let (h3, _) = apply(.heading(3), h2, NSRange(location: 4, length: 0))
        XCTAssertEqual(h3, "### Section Title")
        let (plain, _) = apply(.heading(3), h3, NSRange(location: 0, length: 0))
        XCTAssertEqual(plain, "Section Title")

        // Multi-line bullet -> numbered -> checklist -> toggle off
        let lines = "one\ntwo\nthree"
        let all = NSRange(location: 0, length: (lines as NSString).length)
        let (bullets, _) = apply(.bulletList, lines, all)
        XCTAssertEqual(bullets, "- one\n- two\n- three")
        let (numbered, _) = apply(.numberedList, bullets, NSRange(location: 0, length: (bullets as NSString).length))
        XCTAssertEqual(numbered, "1. one\n2. two\n3. three")
        let (checks, _) = apply(.checklist, numbered, NSRange(location: 0, length: (numbered as NSString).length))
        XCTAssertEqual(checks, "- [ ] one\n- [ ] two\n- [ ] three")
        let (cleared, _) = apply(.checklist, checks, NSRange(location: 0, length: (checks as NSString).length))
        XCTAssertEqual(cleared, "one\ntwo\nthree")

        // Blockquote toggle
        let (quoted, _) = apply(.blockquote, "note", NSRange(location: 0, length: 4))
        XCTAssertEqual(quoted, "> note")
        let (unquoted, _) = apply(.blockquote, quoted, NSRange(location: 0, length: 6))
        XCTAssertEqual(unquoted, "note")

        // Link wraps text (selecting URL placeholder) and wraps URLs (selecting label)
        let (linkedText, linkSel) = apply(.link, "Clear pH", NSRange(location: 0, length: 8))
        XCTAssertEqual(linkedText, "[Clear pH](https://)")
        XCTAssertEqual((linkedText as NSString).substring(with: linkSel), "https://")

        let (linkedURL, urlSel) = apply(.link, "https://clearph.com", NSRange(location: 0, length: 19))
        XCTAssertEqual(linkedURL, "[link](https://clearph.com)")
        XCTAssertEqual((linkedURL as NSString).substring(with: urlSel), "link")
    }

    func testLiveMarkdownStylerIsLosslessAndEditorActionsSupportUndo() {
        let source = """
        ---
        title: Live
        ---

        # Heading

        Some **bold** and `code` with [a link](https://clearph.com).

        ```swift
        let x = 1
        ```
        """
        let storage = NSTextStorage(string: source)
        QuickLookLiveMarkdownStyler.styleMarkdown(storage, zoom: 1.0)
        XCTAssertEqual(storage.string, source, "Live Markdown styling must never mutate characters")

        // Verify heading font grew larger than body font
        let headingRange = (storage.string as NSString).range(of: "Heading")
        let bodyRange = (storage.string as NSString).range(of: "Some")
        let headingFont = storage.attribute(.font, at: headingRange.location, effectiveRange: nil) as? NSFont
        let bodyFont = storage.attribute(.font, at: bodyRange.location, effectiveRange: nil) as? NSFont
        XCTAssertNotNil(headingFont)
        XCTAssertNotNil(bodyFont)
        XCTAssertGreaterThan(headingFont!.pointSize, bodyFont!.pointSize)

        // Verify Markdown toolbar action applies cleanly and supports Undo when hosted in a window
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let container = NSTextContainer(size: NSSize(width: 600, height: 1000))
        let lm = NSLayoutManager()
        let ts = NSTextStorage(string: "hello world")
        ts.addLayoutManager(lm)
        lm.addTextContainer(container)
        let tv = QuickLookTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400), textContainer: container)
        tv.isEditable = true
        tv.allowsUndo = true
        window.contentView = tv
        tv.setSelectedRange(NSRange(location: 6, length: 5))
        tv.applyMarkdownAction(.bold)
        XCTAssertEqual(tv.string, "hello **world**")
        XCTAssertEqual(tv.undoManager?.canUndo, true)
        tv.undoManager?.undo()
        XCTAssertEqual(tv.string, "hello world")
    }
}
