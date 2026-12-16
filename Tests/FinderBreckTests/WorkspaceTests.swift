import XCTest
@testable import FinderBreck
import FinderBreckCore

@MainActor final class WorkspaceTests: XCTestCase {
    func testSessionRoundTripPreservesTabsOptionsAndActivePane() throws {
        let suite = NSTemporaryDirectory() + "FinderBreckWorkspace-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = FileManager.default.temporaryDirectory
        let original = Workspace(preferences: defaults, startPath: root)
        original.left.add(root.appendingPathComponent("missing"))
        original.left.tab.viewMode = .icons; original.left.tab.filter = "needle"
        original.left.tab.groupListByKind = true
        original.left.tab.sort = .size; original.left.tab.ascending = false
        original.left.tab.showHidden = true; original.left.tab.foldersFirst = false
        original.stackedPanes = true; original.activeRight = true; original.inspector = false; original.shelfVisible = false
        original.saveSession()
        let reopened = Workspace(preferences: defaults)
        XCTAssertEqual(reopened.snapshot, original.snapshot)
        XCTAssertEqual(reopened.left.tabs.count, 2)
        XCTAssertEqual(reopened.left.tab.url.lastPathComponent, "missing")
        XCTAssertFalse(reopened.inspector)
        XCTAssertTrue(reopened.activeRight)
    }
    func testPerWindowRestoreOverridesLastSharedSessionWithoutReplacingIt() throws {
        let suite = NSTemporaryDirectory() + "FinderBreckScene-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = Workspace(preferences: defaults, startPath: URL(fileURLWithPath: "/tmp"))
        first.left.tab.viewMode = .columns; first.left.add(URL(fileURLWithPath: "/"))
        first.right.tab.filter = "one"; first.stackedPanes = true
        let savedFirst = try JSONDecoder().decode(WorkspaceSnapshot.self, from: JSONEncoder().encode(first.snapshot))
        let second = Workspace(preferences: defaults, startPath: URL(fileURLWithPath: "/Applications"))
        second.left.tab.viewMode = .icons; second.saveSession()
        let restored = Workspace(preferences: defaults, restoring: savedFirst)
        XCTAssertEqual(restored.snapshot, savedFirst)
        XCTAssertEqual(Workspace(preferences: defaults).snapshot, second.snapshot)
        let explicit = Workspace(preferences: defaults, startPath: URL(fileURLWithPath: "/"), restoring: savedFirst)
        XCTAssertEqual(explicit.left.tabs.count, 1)
        XCTAssertEqual(explicit.left.tab.url.path, "/")
    }
    func testWindowRegistryRestoresDistinctIDsAndPreservesQuitButRemovesClosedWindows() throws {
        let suite = NSTemporaryDirectory() + "FinderBreckWindowRegistry-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = Workspace(preferences: defaults, startPath: URL(fileURLWithPath: "/tmp"))
        let b = Workspace(preferences: defaults, startPath: URL(fileURLWithPath: "/Applications"))
        a.left.tab.viewMode = .columns; b.left.tab.viewMode = .icons
        let idA = UUID(), idB = UUID()
        let initial = WindowSessions(preferences: defaults)
        initial.record(idA, workspace: a.snapshot); initial.record(idB, workspace: b.snapshot)
        let loaded = WindowSessions(preferences: defaults)
        XCTAssertEqual(loaded.claim(nil), idA)
        XCTAssertEqual(loaded.snapshot(for: idA), a.snapshot)
        XCTAssertEqual(loaded.snapshot(for: idB), b.snapshot)
        loaded.record(idA, workspace: a.snapshot)
        XCTAssertEqual(loaded.additionalWindows(excluding: idA), [idB])
        XCTAssertTrue(loaded.additionalWindows(excluding: idB).isEmpty)
        XCTAssertEqual(loaded.claim(idB), idB)
        XCTAssertNotEqual(loaded.claim(nil), idA)
        loaded.close(idB)
        XCTAssertEqual(WindowSessions(preferences: defaults).records.map(\.id), [idA])
        loaded.terminating = true; loaded.close(idA)
        XCTAssertEqual(WindowSessions(preferences: defaults).records.map(\.id), [idA])
    }
    func testLegacySnapshotAndInvalidActiveIndexAreSafe() throws {
        let suite = NSTemporaryDirectory() + "FinderBreckLegacy-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = Data(#"{"left":["/tmp"],"right":["/"],"dual":false}"#.utf8)
        var snapshot = try JSONDecoder().decode(WorkspaceSnapshot.self, from: old)
        snapshot.leftIndex = 900; snapshot.rightIndex = -50
        let workspace = Workspace(preferences: defaults, startPath: URL(fileURLWithPath: "/tmp"))
        workspace.apply(snapshot)
        XCTAssertEqual(workspace.left.tab.url.path, "/tmp")
        XCTAssertEqual(workspace.right.tab.url.path, "/")
        XCTAssertFalse(workspace.dual)
    }
    func testNamedPresetsPersistRestoreAndRemove() throws {
        let suite = NSTemporaryDirectory() + "FinderBreckPresets-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let workspace = Workspace(preferences: defaults, startPath: URL(fileURLWithPath: "/tmp"))
        workspace.savePreset(named: "  Work  ")
        let reloaded = Workspace(preferences: defaults, startPath: URL(fileURLWithPath: "/"))
        reloaded.apply(try XCTUnwrap(reloaded.presets["Work"]))
        XCTAssertEqual(reloaded.left.tab.url.path, "/tmp")
        reloaded.removePreset(named: "Work")
        XCTAssertTrue(Workspace(preferences: defaults, startPath: URL(fileURLWithPath: "/tmp")).presets.isEmpty)
    }
    func testFolderBookmarksPersistNamesOrderAndVisibility() throws {
        let suite = NSTemporaryDirectory() + "FinderBreckBookmarks-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let workspace = Workspace(preferences: defaults, startPath: URL(fileURLWithPath: "/tmp"))
        let store = workspace.bookmarks
        store.add(URL(fileURLWithPath: "/tmp")); store.add(URL(fileURLWithPath: "/tmp")); store.add(URL(fileURLWithPath: "/"))
        XCTAssertEqual(store.items.count, 2)
        let id = store.items[0].id
        store.rename(id, to: "  Working files  "); store.move(id, by: 1)
        store.rename(id, to: "   "); store.move(id, by: 1)
        let loaded = FolderBookmarks(preferences: defaults)
        XCTAssertEqual(loaded.items.map(\.path), ["/", "/tmp"])
        XCTAssertEqual(loaded.items[1].name, "Working files")
        loaded.remove(id)
        XCTAssertEqual(FolderBookmarks(preferences: defaults).items.count, 1)
        workspace.bookmarksVisible = false; workspace.saveSession()
        XCTAssertFalse(Workspace(preferences: defaults).bookmarksVisible)
    }
    func testWindowWorkspacesNavigateIndependentlyButShareQueue() throws {
        let suite = NSTemporaryDirectory() + "FinderBreckWindows-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let queue = TransferQueue()
        let one = Workspace(preferences: defaults, startPath: URL(fileURLWithPath: "/tmp"), transfers: queue)
        let two = Workspace(preferences: defaults, startPath: URL(fileURLWithPath: "/tmp"), transfers: queue)
        one.left.tab.navigate(URL(fileURLWithPath: "/"))
        one.left.tab.viewMode = .columns; one.stackedPanes = true
        XCTAssertEqual(two.left.tab.url.path, "/tmp")
        XCTAssertFalse(two.stackedPanes)
        XCTAssertTrue(one.transfers === two.transfers)
        XCTAssertFalse(one.left.tab === two.left.tab)
    }

}
