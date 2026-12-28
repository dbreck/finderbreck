import XCTest
@testable import FinderBreck

@MainActor final class FinderBasicsTests: XCTestCase {
    private func workspace(_ folder: URL) -> Workspace { Workspace(preferences: UserDefaults(suiteName: NSTemporaryDirectory() + "Basics.\(UUID())")!, startPath: folder) }

    func testNewWindowShowsOnlyTheFolderAskedFor() {
        let model = workspace(URL(fileURLWithPath: "/usr"))
        model.left.tab.viewMode = .columns; model.left.add(URL(fileURLWithPath: "/usr/lib")); model.left.tab.filter = "x"
        let next = model.snapshot.showing(URL(fileURLWithPath: "/usr/bin"))
        XCTAssertEqual(next.left, ["/usr/bin"]); XCTAssertEqual(next.leftTabs?.map(\.path), ["/usr/bin"])
        XCTAssertEqual(next.leftTabs?.first?.filter, ""); XCTAssertFalse(next.dual)
        let opened = workspace(URL(fileURLWithPath: "/usr")); opened.apply(next)
        XCTAssertEqual(opened.active.tabs.map(\.url.path), ["/usr/bin"])
        XCTAssertEqual(model.left.tabs.count, 2, "The first window keeps its tabs")
    }
    func testAFolderIsHandedToItsWindowOnce() {
        let id = NewWindows.hold(URL(fileURLWithPath: "/usr"))
        XCTAssertEqual(NewWindows.take(id)?.path, "/usr"); XCTAssertNil(NewWindows.take(id))
    }
    func testTheStartupDiskCanNotBeEjected() throws {
        for path in ["/", "/Users", "/Volumes", "/Volumes/nothing-here"] { XCTAssertNil(Workspace.ejectable(URL(fileURLWithPath: path)), path) }
        let startup = try FileManager.default.contentsOfDirectory(atPath: "/Volumes").filter { (try? FileManager.default.destinationOfSymbolicLink(atPath: "/Volumes/" + $0)) == "/" }
        for name in startup { XCTAssertNil(Workspace.ejectable(URL(fileURLWithPath: "/Volumes/\(name)/Users")), name) }
    }
    func testTrashListsHiddenFilesButNotFindersNotes() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Trash-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in [".env", ".DS_Store", "notes.txt"] { try "x".write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        XCTAssertEqual(Set(try Workspace.trashed(in: folder).map(\.lastPathComponent)), [".env", "notes.txt"])
    }
    func testDeselectAll() {
        let model = workspace(URL(fileURLWithPath: "/usr")), end = Date(timeIntervalSinceNow: 4)
        while model.active.tab.items.isEmpty, Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        for mode in [BrowserViewMode.list, .icons] {
            model.active.tab.viewMode = mode
            model.active.tab.selection = Set(model.active.tab.items.map(\.url))
            XCTAssertTrue(model.active.tab.hasSelection)
            model.deselectAll()
            XCTAssertFalse(model.active.tab.hasSelection)
        }
    }
}
