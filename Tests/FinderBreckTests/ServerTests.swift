import XCTest
import AppKit
import SwiftUI
@testable import FinderBreck
@testable import FinderBreckCore

@MainActor final class ServerTests: XCTestCase {
    private func preferences() -> UserDefaults { UserDefaults(suiteName: NSTemporaryDirectory() + "Servers.\(UUID())")! }

    func testRecentServersKeepTheirOrderAndSavedOnesStay() throws {
        let store = preferences(), list = ServerList(preferences: store)
        list.connected(try ServerAddress("smb://dan:secret@first/public"))
        list.toggleKept(list.entries[0])
        for number in 1...14 { list.connected(try ServerAddress("smb://server\(number)")) }
        XCTAssertEqual(list.kept.map(\.address), ["smb://dan@first/public"])
        XCTAssertEqual(list.recent.count, 10)
        XCTAssertEqual(list.recent.first?.address, "smb://server14")
        list.connected(try ServerAddress("smb://server9"))
        XCTAssertEqual(list.recent.first?.address, "smb://server9")
        XCTAssertEqual(list.recent.count, 10)
        XCTAssertEqual(ServerList(preferences: store).entries, list.entries)
    }
    func testFavoriteOnADisconnectedServerKnowsWhereItCameFrom() throws {
        let list = ServerList(preferences: preferences()), volume = URL(fileURLWithPath: "/Volumes/fb-test-\(UUID())")
        list.remember([SidebarLocation(url: volume, name: "public", server: URL(string: "smb://guest:@danlinux/public"))])
        XCTAssertEqual(list.offline(volume.appendingPathComponent("docs/2026"))?.saved, "smb://guest:@danlinux/public")
        XCTAssertNil(list.offline(URL(fileURLWithPath: "/Volumes/never-seen/docs")))
        XCTAssertNil(list.offline(FileManager.default.homeDirectoryForCurrentUser))
    }
    func testMountedVolumesAreRecognized() {
        XCTAssertTrue(ServerConnection.isMounted("/"))
        XCTAssertFalse(ServerConnection.isMounted("/Volumes/nothing-\(UUID())"))
    }
    func testCancellingEndsTheWait() async throws {
        let connection = ServerConnection(), address = try ServerAddress("smb://192.0.2.1/public")
        let started = Date()
        Task { try? await Task.sleep(for: .milliseconds(400)); connection.cancel() }
        let outcome = await connection.connect(to: address, asking: false)
        XCTAssertEqual(outcome, .cancelled)
        XCTAssertLessThan(Date().timeIntervalSince(started), 4)
    }
    /// Against a real server with a guest folder "public" and a folder "My Files" for one user:
    ///
    ///     FINDERBRECK_SMB_HOST=server FINDERBRECK_SMB_LOGIN=user:password swift test --filter ServerTests/testRealServer
    func testRealServer() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let host = environment["FINDERBRECK_SMB_HOST"], let login = environment["FINDERBRECK_SMB_LOGIN"] else { throw XCTSkip("Set FINDERBRECK_SMB_HOST and FINDERBRECK_SMB_LOGIN to connect to a real server.") }
        func connect(_ text: String) async throws -> ServerConnection.Outcome { await ServerConnection().connect(to: try ServerAddress(text), asking: false) }
        guard case .connected(let open) = try await connect("smb://guest@\(host)/public"), let folder = open.first else { return XCTFail("The guest folder didn’t connect") }
        XCTAssertFalse(try DirectoryListing.children(of: folder, includeHidden: false, keys: []).isEmpty)
        let again = try await connect("smb://guest@\(host)/public")
        XCTAssertEqual(again, .connected(open), "Connecting twice goes to the same place")
        let missing = try await connect("smb://guest@\(host)/nothere")
        if case .failed(let reason) = missing { XCTAssertTrue(reason.contains("nothere"), reason) } else { XCTFail("A missing folder connected") }
        let place = try XCTUnwrap(SidebarLocation.all().first { $0.url.path == folder.path })
        XCTAssertTrue(place.ejectable)
        let list = ServerList(preferences: preferences())
        list.remember([place])
        XCTAssertNil(list.offline(folder.appendingPathComponent("docs")), "It is connected now")
        try await FileManager.default.unmountVolume(at: folder, options: [.allPartitionsAndEjectDisk, .withoutUI])
        XCTAssertEqual(list.offline(folder.appendingPathComponent("docs"))?.host, host)
        let wrong = try await connect("smb://\(login.split(separator: ":")[0]):wrong@\(host)/My Files")
        XCTAssertEqual(wrong, .failed(ServerConnection.explain(EAUTH, try ServerAddress("smb://\(host)/My Files"))))
        guard case .connected(let mine) = try await connect("smb://\(login)@\(host)/My Files") else { return XCTFail("The private folder didn’t connect") }
        try await FileManager.default.unmountVolume(at: mine[0], options: [.withoutUI])
    }
    /// The same server through the window: an address typed in the path field, then a favorite whose server has gone away.
    func testRealServerThroughTheWindow() throws {
        guard let host = ProcessInfo.processInfo.environment["FINDERBRECK_SMB_HOST"] else { throw XCTSkip("Set FINDERBRECK_SMB_HOST to connect to a real server.") }
        func wait(_ seconds: TimeInterval = 15, until done: () -> Bool) {
            let end = Date(timeIntervalSinceNow: seconds)
            while !done(), Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        }
        _ = NSApplication.shared
        let workspace = Workspace(preferences: preferences(), startPath: FileManager.default.temporaryDirectory)
        workspace.dual = false; workspace.inspector = false
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 1100, height: 700), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: BrowserWindow(workspace: workspace))
        workspace.window = window
        window.orderFrontRegardless()
        defer { window.close() }
        let tab = workspace.active.tab, address = "smb://guest:@\(host)/public"
        workspace.connect(to: address)
        wait { tab.url.path.hasPrefix("/Volumes/") && tab.items.contains { $0.name == "docs" } && workspace.sheet == nil }
        let volume = tab.url
        // Everything after this disconnects that folder, so it must be the test server's.
        guard volume.path.hasPrefix("/Volumes/public"), volume.pathComponents.count == 3 else { return XCTFail("Never connected: \(volume.path)") }
        XCTAssertNil(workspace.sheet, "The window closes once it is connected")
        wait(3) { ServerList.shared.entries.contains { $0.address == address } }
        defer { ServerList.shared.entries.filter { $0.address == address }.forEach(ServerList.shared.remove) }

        // Ordinary work on the server's files.
        let local = FileManager.default.temporaryDirectory.appendingPathComponent("fb-\(UUID().uuidString.prefix(6)).txt"), there = volume.appendingPathComponent(local.lastPathComponent)
        try "from the Mac".write(to: local, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: local) }
        func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
        workspace.drop([local], into: volume, move: false)
        wait { exists(there) && !workspace.busy && tab.items.contains { $0.name == there.lastPathComponent } }
        XCTAssertEqual(try? String(contentsOf: there, encoding: .utf8), "from the Mac", workspace.message ?? "")
        let renamed = volume.appendingPathComponent("renamed-" + there.lastPathComponent)
        if let item = tab.items.first(where: { $0.name == there.lastPathComponent }) { Task { _ = await workspace.rename(item, to: renamed.lastPathComponent) } }
        wait { exists(renamed) && !workspace.busy && tab.items.contains { $0.name == renamed.lastPathComponent } }
        XCTAssertTrue(exists(renamed), workspace.message ?? "Rename did nothing")
        // Deleting asks first, in an alert a test can't answer, so this checks only that it will.
        XCTAssertFalse(ServerFiles.hasTrash(for: renamed))
        try? FileManager.default.removeItem(at: renamed)

        tab.navigate(FileManager.default.temporaryDirectory)
        wait { !tab.loading }
        ServerList.shared.remember(SidebarLocation.all())
        try FileManager.default.unmountVolumeSync(volume)
        XCTAssertFalse(ServerConnection.isMounted(volume.path))
        workspace.visit(volume.appendingPathComponent("docs"))
        wait { tab.url.path == volume.path + "/docs" && workspace.sheet == nil }
        XCTAssertEqual(tab.url.path, volume.path + "/docs", "The favorite brings its server back and opens the right folder")
        tab.navigate(FileManager.default.temporaryDirectory); wait { !tab.loading }
        try FileManager.default.unmountVolumeSync(volume)
    }
}
private extension FileManager {
    func unmountVolumeSync(_ volume: URL) throws {
        var result: Error??
        unmountVolume(at: volume, options: [.withoutUI]) { error in DispatchQueue.main.async { result = .some(error) } }
        while result == nil { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        if let error = result ?? nil { throw error }
    }
}
