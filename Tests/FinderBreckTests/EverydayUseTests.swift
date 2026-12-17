import XCTest
import SwiftUI
import AppKit
@testable import FinderBreck
@testable import FinderBreckCore

/// The things done all day, driven through the real window: opening shortcuts that are links, renaming, opening, going up.
@MainActor final class EverydayUseTests: XCTestCase {
    private var root: URL!
    private var workspace: Workspace!
    private var window: NSWindow!

    /// Called by each test rather than from an async `setUp`, which would hold the main queue the folder listing arrives on.
    private func start() throws {
        let made = FileManager.default.temporaryDirectory.appendingPathComponent("FinderBreckUse-\(UUID())")
        try FileManager.default.createDirectory(at: made.appendingPathComponent("project/inner"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: made.appendingPathComponent("shortcuts"), withIntermediateDirectories: true)
        root = DirectoryListing.resolved(made)
        try "a".write(to: root.appendingPathComponent("project/notes.txt"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("shortcuts/My Project"), withDestinationURL: root.appendingPathComponent("project"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("shortcuts/Gone"), withDestinationURL: root.appendingPathComponent("nowhere"))
        _ = NSApplication.shared
        workspace = Workspace(preferences: UserDefaults(suiteName: NSTemporaryDirectory() + "EverydayUse.\(UUID())")!, startPath: root.appendingPathComponent("project"))
        workspace.dual = false; workspace.inspector = false; workspace.left.tab.viewMode = .list
        window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 1100, height: 700), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: BrowserWindow(workspace: workspace))
        workspace.window = window
        window.orderFrontRegardless()
        wait { self.tab.items.count == 2 && self.table != nil }
    }
    override func tearDown() async throws { window?.close(); try? FileManager.default.removeItem(at: root) }

    private var tab: BrowserTab { workspace.active.tab }
    private var table: FileTable? { all(FileTable.self, in: window.contentView!).first }
    private func all<T: NSView>(_ type: T.Type, in view: NSView) -> [T] { (view as? T).map { [$0] } ?? view.subviews.flatMap { all(type, in: $0) } }
    private func wait(_ seconds: TimeInterval = 4, until done: () -> Bool) {
        let end = Date(timeIntervalSinceNow: seconds)
        while !done(), Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
    }
    private func press(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = []) {
        table?.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!)
    }
    private func choose(_ name: String) throws {
        let row = try XCTUnwrap(tab.visible.firstIndex { $0.name == name })
        table?.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        wait { self.tab.selection.first?.lastPathComponent == name }
    }

    /// The reported bug: a Favorites shortcut that is a link showed an error instead of its files.
    func testFavoriteThatIsALinkOpensItsFolder() throws {
        try start()
        tab.navigate(root)
        wait { self.tab.items.count == 2 && !self.tab.loading }
        workspace.visit(root.appendingPathComponent("shortcuts/My Project"))
        wait { self.tab.items.contains { $0.name == "notes.txt" } }
        XCTAssertNil(tab.problem)
        XCTAssertEqual(tab.url.path, root.appendingPathComponent("project").path)
        XCTAssertEqual(Set(tab.items.map(\.name)), ["inner", "notes.txt"])
    }
    /// Clicking a favorite in Column View must show the favorite's contents as the first column, not its parent folder.
    func testClickingChildFavoriteInColumnViewShowsFavoriteAsFirstColumn() throws {
        try start()
        tab.viewMode = .columns
        tab.navigate(root)
        wait { self.tab.items.count == 2 && !self.tab.loading && self.all(ColumnTableView.self, in: self.window.contentView!).count == 1 }

        // Direct folder favorite inside the current column root
        let project = root.appendingPathComponent("project")
        workspace.visit(project)
        wait {
            self.tab.url.path == project.path
                && !self.tab.loading
                && self.tab.items.contains { $0.name == "notes.txt" }
                && self.all(ColumnTableView.self, in: self.window.contentView!).count == 1
        }
        XCTAssertEqual(tab.columnRoot?.path, project.path)
        XCTAssertEqual(tab.columnDirectories.map(\.path), [project.standardizedFileURL.path])
        let tables = all(ColumnTableView.self, in: window.contentView!)
        XCTAssertEqual(tables.count, 1, "First column should be the favorite folder itself, with no parent column")
        XCTAssertEqual(tables.first?.numberOfRows, 2)

        // Symlinked favorite pointing to a child of the current column root
        tab.navigate(root)
        wait { self.tab.url.path == self.root.path && !self.tab.loading }
        workspace.visit(root.appendingPathComponent("shortcuts/My Project"))
        wait {
            self.tab.url.path == project.path
                && !self.tab.loading
                && self.all(ColumnTableView.self, in: self.window.contentView!).count == 1
        }
        XCTAssertEqual(tab.columnDirectories.map(\.path), [project.standardizedFileURL.path])
        XCTAssertEqual(all(ColumnTableView.self, in: window.contentView!).count, 1)
    }
    /// The same bug in Column View: the next column said the file couldn't be opened.
    func testLinkedFolderListsInTheNextColumn() throws {
        try start()
        tab.viewMode = .columns
        tab.navigate(root.appendingPathComponent("shortcuts"))
        wait { self.tab.items.contains { $0.name == "My Project" } }
        let link = try XCTUnwrap(tab.visible.first { $0.name == "My Project" })
        XCTAssertTrue(link.browsable)
        tab.selectInColumn([link], directory: tab.url, among: tab.visible)
        wait { self.all(ColumnTableView.self, in: self.window.contentView!).last?.numberOfRows == 2 && self.tab.items.contains { $0.name == "notes.txt" } }
        XCTAssertNil(tab.problem)
        XCTAssertEqual(Set(tab.items.map(\.name)), ["inner", "notes.txt"])
    }
    func testBrokenLinkSaysWhatIsMissing() throws {
        try start()
        tab.navigate(root.appendingPathComponent("shortcuts/Gone"))
        wait { self.tab.problem != nil }
        XCTAssertTrue(tab.problem?.message.contains("nowhere") == true, tab.problem?.message ?? "no message")
    }
    func testReturnRenamesInPlace() throws {
        try start()
        try choose("notes.txt")
        press(36, "\r")
        wait { self.window.firstResponder is NSTextView }
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        XCTAssertEqual((editor.string as NSString).substring(with: editor.selectedRange()), "notes", "The extension stays out of the selection")
        editor.insertText("ideas", replacementRange: editor.selectedRange())
        editor.insertNewline(nil)
        wait { self.tab.items.contains { $0.name == "ideas.txt" } }
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("project/ideas.txt").path))
        wait { self.workspace.undoable != nil }
        workspace.undo()
        wait { self.tab.items.contains { $0.name == "notes.txt" } }
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("project/notes.txt").path))
    }
    func testEscapeLeavesTheNameAlone() throws {
        try start()
        try choose("notes.txt")
        press(36, "\r")
        wait { self.window.firstResponder is NSTextView }
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        editor.insertText("ideas", replacementRange: editor.selectedRange())
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        wait(0.4) { false }
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("project/notes.txt").path))
        XCTAssertTrue(window.firstResponder is FileTable, "The keyboard goes back to the files")
    }
    func testOpenFolderAndGoBackUp() throws {
        try start()
        try choose("inner")
        press(125, "\u{F701}", .command)
        wait { self.tab.url.lastPathComponent == "inner" }
        XCTAssertEqual(tab.url.lastPathComponent, "inner")
        wait { !self.tab.loading }
        press(126, "\u{F700}", .command)
        wait { self.tab.url.lastPathComponent == "project" }
        XCTAssertEqual(tab.url.path, root.appendingPathComponent("project").path)
    }
    func testMovingAFileBetweenFoldersCanBeUndone() throws {
        try start()
        let file = root.appendingPathComponent("project/notes.txt"), inner = root.appendingPathComponent("project/inner")
        workspace.drop([file], into: inner, move: true)
        wait { FileManager.default.fileExists(atPath: inner.appendingPathComponent("notes.txt").path) && self.workspace.undoable != nil }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        workspace.undo()
        wait { FileManager.default.fileExists(atPath: file.path) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }
    /// What arrives when another app uses "Show in Finder" while FinderBreck is the default file browser.
    func testShowInFinderFromAnotherAppSelectsTheFile() throws {
        try start()
        try "x".write(to: root.appendingPathComponent("project/inner/deep.txt"), atomically: true, encoding: .utf8)
        let files = NSAppleEventDescriptor.list()
        files.insert(NSAppleEventDescriptor(fileURL: root.appendingPathComponent("project/inner/deep.txt")), at: 0)
        workspace.revealExternalURLs(AppDelegate.files(in: files), selecting: true)
        wait { self.tab.selection.first?.lastPathComponent == "deep.txt" }
        XCTAssertEqual(tab.url.lastPathComponent, "inner")
        XCTAssertEqual(tab.selection.map(\.lastPathComponent), ["deep.txt"])
    }
    func testZoomMakesRowsBigger() throws {
        try start()
        let options = ViewOptions.shared, before = options.zoom
        defer { options.zoom = before }
        options.zoom = 1; wait(0.3) { false }
        let small = table?.rowHeight ?? 0
        options.zoom = 1.6; wait { (self.table?.rowHeight ?? 0) > small * 1.3 }
        XCTAssertGreaterThan(table?.rowHeight ?? 0, small * 1.3)
    }
}
