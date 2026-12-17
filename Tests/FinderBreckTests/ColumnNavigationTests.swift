import XCTest
@testable import FinderBreck
import FinderBreckCore

@MainActor final class ColumnNavigationTests: XCTestCase {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderBreckColumns-\(UUID())")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("A/Deep"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("B"), withIntermediateDirectories: true)
        try Data("one".utf8).write(to: root.appendingPathComponent("A/one.txt"))
        try Data("two".utf8).write(to: root.appendingPathComponent("A/two.txt"))
        return root
    }
    private func loaded(_ tab: BrowserTab) async throws {
        for _ in 0..<200 { if !tab.loading { return }; try await Task.sleep(for: .milliseconds(10)) }
        XCTFail("Listing timed out")
    }
    func testFolderSelectionKeepsActionsAndHistoryWhileAppendingColumns() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let tab = BrowserTab(root); try await loaded(tab); tab.viewMode = .columns
        let a = try XCTUnwrap(tab.items.first { $0.name == "A" })
        tab.selectInColumn([a], directory: root); try await loaded(tab)
        XCTAssertEqual(tab.url.path, a.url.path)
        XCTAssertEqual(tab.columnDirectories.map(\.lastPathComponent), [root.lastPathComponent, "A"])
        XCTAssertEqual(tab.selected.map(\.name), ["A"])
        XCTAssertEqual(tab.selection, [a.url])
        tab.back(); try await loaded(tab)
        XCTAssertEqual(tab.url.path, root.path); XCTAssertTrue(tab.selected.isEmpty)
        tab.forward(); try await loaded(tab)
        XCTAssertEqual(tab.url.path, a.url.path)
    }
    func testSiblingSelectionPrunesTrailAndMultiSelectionUsesContainingFolder() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let tab = BrowserTab(root); try await loaded(tab); tab.viewMode = .columns
        let a = try XCTUnwrap(tab.items.first { $0.name == "A" }), b = try XCTUnwrap(tab.items.first { $0.name == "B" })
        tab.selectInColumn([a], directory: root); try await loaded(tab)
        let files = tab.items.filter { !$0.directory }
        tab.selectInColumn(files, directory: a.url)
        XCTAssertEqual(tab.selected.count, 2); XCTAssertEqual(tab.url.path, a.url.path)
        tab.selectInColumn([b], directory: root); try await loaded(tab)
        XCTAssertEqual(tab.columnDirectories.last?.lastPathComponent, "B")
        XCTAssertFalse(tab.columnDirectories.contains(a.url)); XCTAssertEqual(tab.selected.map(\.name), ["B"])
    }
    func testDirectNavigationClearsOldSelectionAndOtherPaneIsIndependent() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let left = BrowserTab(root), right = BrowserTab(root)
        try await loaded(left); try await loaded(right); left.viewMode = .columns
        let a = try XCTUnwrap(left.items.first { $0.name == "A" })
        left.selectInColumn([a], directory: root); try await loaded(left)
        left.navigate(root.appendingPathComponent("B")); try await loaded(left)
        XCTAssertTrue(left.selected.isEmpty); XCTAssertEqual(right.url.path, root.path)
        XCTAssertEqual(right.viewMode, .list)
    }
    func testFilterRemovesHiddenSelectionsAndViewSwitchRetainsVisibleFiles() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let tab = BrowserTab(root.appendingPathComponent("A")); try await loaded(tab)
        tab.viewMode = .columns
        tab.selectInColumn(tab.items.filter { !$0.directory }, directory: tab.url)
        tab.filter = "two"
        XCTAssertEqual(tab.selected.map(\.name), ["two.txt"])
        tab.viewMode = .list
        XCTAssertEqual(tab.selected.map(\.name), ["two.txt"])
        tab.viewMode = .columns
        XCTAssertEqual(tab.columnSelection.map(\.name), ["two.txt"])
    }
    func testViewPreferencesAndWidthsSurviveRecreationWithoutChangingOtherPane() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let suite = NSTemporaryDirectory() + "FinderBreckPreferences-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let left = BrowserTab(root, preferences: defaults, preferenceKey: "left")
        left.viewMode = .columns
        left.setColumnWidth(325, for: root)
        left.setColumnWidth(900, for: root.appendingPathComponent("A"))
        left.setColumnWidth(.nan, for: root)
        let restored = BrowserTab(root, preferences: defaults, preferenceKey: "left")
        let right = BrowserTab(root, preferences: defaults, preferenceKey: "right")
        try await loaded(restored); try await loaded(right)
        XCTAssertEqual(restored.viewMode, .columns)
        XCTAssertEqual(restored.columnRoot, root)
        XCTAssertEqual(restored.columnWidth(for: root), 325)
        XCTAssertEqual(restored.columnWidth(for: root.appendingPathComponent("A")), 480)
        XCTAssertEqual(right.viewMode, .list)
        XCTAssertEqual(right.columnWidth(for: root), 220)
    }
    func testLexicalTrailDoesNotConfuseSiblingPrefixesAndRetainsLinks() {
        let root = URL(fileURLWithPath: "/tmp/root")
        XCTAssertEqual(ColumnPath.directories(root: root, current: URL(fileURLWithPath: "/tmp/rootish/child")).count, 1)
        XCTAssertEqual(ColumnPath.directories(root: root, current: root.appendingPathComponent("link/child")).map(\.lastPathComponent), ["root", "link", "child"])
        XCTAssertEqual(ColumnPath.directories(root: URL(fileURLWithPath: "/"), current: URL(fileURLWithPath: "/tmp/root")).map(\.path), ["/", "/tmp", "/tmp/root"])
    }
    func testDirectNavigationToDescendantStartsColumnsAtDestination() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let tab = BrowserTab(root); try await loaded(tab); tab.viewMode = .columns
        let aURL = root.appendingPathComponent("A")
        let deepURL = root.appendingPathComponent("A/Deep")

        // Jumping directly to a subfolder (e.g. clicking a favorite) makes it the first column, with no parent column.
        tab.navigate(aURL); try await loaded(tab)
        XCTAssertEqual(tab.columnRoot?.path, aURL.path)
        XCTAssertEqual(tab.columnDirectories.map(\.path), [aURL.path])

        // Stepping into a subfolder from there appends a column, and jumping directly to the same folder re-roots at it.
        let deep = try XCTUnwrap(tab.items.first { $0.name == "Deep" })
        tab.selectInColumn([deep], directory: aURL); try await loaded(tab)
        XCTAssertEqual(tab.columnDirectories.map(\.path), [aURL.path, deepURL.path])

        tab.navigate(deepURL); try await loaded(tab)
        XCTAssertEqual(tab.columnRoot?.path, deepURL.path)
        XCTAssertEqual(tab.columnDirectories.map(\.path), [deepURL.path])

        // Back and Forward preserve the column root from each navigation step.
        tab.back(); try await loaded(tab)
        XCTAssertEqual(tab.url.path, aURL.path)
        XCTAssertEqual(tab.columnDirectories.map(\.path), [aURL.path])
        tab.back(); try await loaded(tab)
        XCTAssertEqual(tab.url.path, root.path)
        XCTAssertEqual(tab.columnDirectories.map(\.path), [root.path])
        tab.forward(); try await loaded(tab)
        XCTAssertEqual(tab.url.path, aURL.path)
        XCTAssertEqual(tab.columnDirectories.map(\.path), [aURL.path])
    }
    func testGoUpTrimsTrailWithinColumnRootAndReRootsAboveIt() async throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let aURL = root.appendingPathComponent("A")
        let tab = BrowserTab(root); try await loaded(tab); tab.viewMode = .columns
        let a = try XCTUnwrap(tab.items.first { $0.name == "A" })
        tab.selectInColumn([a], directory: root); try await loaded(tab)
        let deep = try XCTUnwrap(tab.items.first { $0.name == "Deep" })
        tab.selectInColumn([deep], directory: aURL); try await loaded(tab)
        XCTAssertEqual(tab.columnDirectories.map(\.lastPathComponent), [root.lastPathComponent, "A", "Deep"])

        tab.goUp(); try await loaded(tab)
        XCTAssertEqual(tab.columnDirectories.map(\.lastPathComponent), [root.lastPathComponent, "A"])

        tab.goUp(); try await loaded(tab)
        XCTAssertEqual(tab.columnDirectories.map(\.lastPathComponent), [root.lastPathComponent])

        tab.goUp(); try await loaded(tab)
        let parent = root.deletingLastPathComponent()
        XCTAssertEqual(tab.columnRoot?.path, parent.path)
        XCTAssertEqual(tab.columnDirectories.map(\.path), [parent.path])
    }
}
