import XCTest
@testable import FinderBreck

@MainActor final class DirectoryLifecycleTests: XCTestCase {
    private func eventually(_ condition: () -> Bool) async throws {
        for _ in 0..<400 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Directory observation did not converge")
    }
    func testRecreatedPathRebindsAndKeepsObserving() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderBreckWatch-\(UUID())")
        let folder = root.appendingPathComponent("folder"), moved = root.appendingPathComponent("moved")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let tab = BrowserTab(folder)
        try await eventually { !tab.loading }
        // Wait for watcher installation independently of the initial listing.
        try await Task.sleep(for: .milliseconds(100))
        try FileManager.default.moveItem(at: folder, to: moved)
        try await eventually { tab.error != nil }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data("replacement".utf8).write(to: folder.appendingPathComponent("new"))
        try await eventually { tab.error == nil && tab.items.map(\.name) == ["new"] }
        try await Task.sleep(for: .milliseconds(100))
        try Data("later".utf8).write(to: folder.appendingPathComponent("later"))
        try await eventually { Set(tab.items.map(\.name)) == ["new", "later"] }
        XCTAssertEqual(tab.url, folder)
        // Events from the renamed old directory must not replace the current listing.
        try Data().write(to: moved.appendingPathComponent("old-only"))
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertFalse(tab.items.contains { $0.name == "old-only" })
    }
    func testInitiallyMissingFolderRecoversFromParentEvent() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderBreckMissing-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("missing")
        let tab = BrowserTab(folder)
        try await eventually { tab.error != nil }
        try await Task.sleep(for: .milliseconds(100))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data().write(to: folder.appendingPathComponent("arrived"))
        try await eventually { tab.error == nil && tab.items.map(\.name) == ["arrived"] }
    }
}
