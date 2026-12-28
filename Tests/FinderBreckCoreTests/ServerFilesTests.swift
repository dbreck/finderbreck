import XCTest
@testable import FinderBreckCore

final class ServerFilesTests: XCTestCase {
    private func folder(in parent: URL) throws -> URL {
        let made = parent.appendingPathComponent("fb-server-\(UUID())")
        try FileManager.default.createDirectory(at: made.appendingPathComponent("tree/Résumé"), withIntermediateDirectories: true)
        for (name, text) in [("a.txt", "from the Mac"), ("tree/b.txt", "bee"), ("tree/Résumé/c.txt", String(repeating: "c", count: 300_000)), ("tree/empty", "")] {
            let file = made.appendingPathComponent(name)
            try text.write(to: file, atomically: true, encoding: .utf8)
            _ = "0081;0;Safari;".withCString { setxattr(file.path, "com.apple.quarantine", $0, 14, 0, 0) }
        }
        return made
    }
    func testDisksInThisMacKeepUsingTheTrash() {
        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("x")
        XCTAssertFalse(ServerFiles.isRemote(home)); XCTAssertTrue(ServerFiles.hasTrash(for: home))
        XCTAssertFalse(try ServerFiles.needsCopy(moving: FileManager.default.homeDirectoryForCurrentUser, to: home))
    }
    func testAMoveThatCannotFinishKeepsTheOriginal() throws {
        let made = try folder(in: FileManager.default.temporaryDirectory); defer { try? FileManager.default.removeItem(at: made) }
        let control = CopyControl(); control.cancel()
        XCTAssertThrowsError(try ServerFiles.move(made.appendingPathComponent("tree"), to: made.appendingPathComponent("moved"), control: control))
        XCTAssertTrue(FileManager.default.fileExists(atPath: made.appendingPathComponent("tree/Résumé/c.txt").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: made.appendingPathComponent("moved").path))
        // Something already there is neither replaced nor cleaned up.
        XCTAssertThrowsError(try ServerFiles.move(made.appendingPathComponent("tree"), to: made.appendingPathComponent("a.txt"), control: CopyControl()))
        XCTAssertEqual(try String(contentsOf: made.appendingPathComponent("a.txt"), encoding: .utf8), "from the Mac")
    }
    /// With a folder on a connected server: FINDERBRECK_SERVER_FOLDER=/Volumes/public swift test --filter ServerFilesTests
    func testFilesOnARealServer() throws {
        guard let path = ProcessInfo.processInfo.environment["FINDERBRECK_SERVER_FOLDER"] else { throw XCTSkip("Set FINDERBRECK_SERVER_FOLDER to a folder on a connected server.") }
        let manager = FileManager.default, made = try folder(in: manager.temporaryDirectory), server = URL(fileURLWithPath: path).appendingPathComponent("fb-\(UUID())")
        try manager.createDirectory(at: server, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: made); try? manager.removeItem(at: server) }
        XCTAssertTrue(ServerFiles.isRemote(server.appendingPathComponent("x")))
        let tree = made.appendingPathComponent("tree"), expected = try ServerFiles.contents(of: tree)

        try OperationPlan(operations: [.copy(source: tree, destination: server.appendingPathComponent("copied"))]).execute(control: CopyControl())
        XCTAssertEqual(try ServerFiles.contents(of: server.appendingPathComponent("copied")), expected)

        let undo = try OperationPlan(operations: [.move(source: tree, destination: server.appendingPathComponent("moved"))]).execute(control: CopyControl())
        XCTAssertFalse(manager.fileExists(atPath: tree.path)); XCTAssertEqual(try ServerFiles.contents(of: server.appendingPathComponent("moved")), expected)
        try OperationPlan(operations: undo).execute(control: CopyControl())
        XCTAssertEqual(try ServerFiles.contents(of: tree), expected, "Undo brings the folder back")

        let note = server.appendingPathComponent("note.txt")
        try "first".write(to: note, atomically: false, encoding: .utf8)
        let snapshot = try TextFileEditor.load(note)
        try TextFileEditor.preview(snapshot: snapshot, text: "second").execute()
        XCTAssertEqual(try String(contentsOf: note, encoding: .utf8), "second")
        try OperationPlan(operations: [.rename(source: note, newName: "Note.txt")]).execute()
        try OperationPlan(operations: [.deletePermanent(source: server.appendingPathComponent("Note.txt"), identity: FileIdentity(url: server.appendingPathComponent("Note.txt")))]).execute()
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: server.path).filter { !$0.hasPrefix("._") }, ["copied"], "Nothing temporary is left behind")
    }
}
