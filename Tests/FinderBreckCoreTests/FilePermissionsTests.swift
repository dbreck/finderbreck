import XCTest
import Darwin
@testable import FinderBreckCore

final class FilePermissionsTests: XCTestCase {
    var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderBreckPermissions-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    func testModeReductionSerializedUndoRedoPreservesContentsAndDirectoryChildren() throws {
        let file = root.appendingPathComponent("file")
        try Data("preserved".utf8).write(to: file)
        chmod(file.path, 0o640)
        XCTAssertThrowsError(try FilePermissions.preview(urls: [file], mode: 0))
        let plan = try FilePermissions.preview(urls: [file], mode: 0o400)
        let decoded = try JSONDecoder().decode(OperationPlan.self, from: JSONEncoder().encode(plan))
        let undo = try decoded.execute()
        XCTAssertEqual(try FilePermissions.read(file).mode, 0o400)
        let redo = try OperationPlan(operations: undo).execute()
        XCTAssertEqual(try FilePermissions.read(file).mode, 0o640)
        XCTAssertEqual(try Data(contentsOf: file), Data("preserved".utf8))
        _ = try OperationPlan(operations: redo).execute()
        XCTAssertEqual(try FilePermissions.read(file).mode, 0o400)
        chmod(file.path, 0o640)
        let folder = root.appendingPathComponent("folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let nested = folder.appendingPathComponent("nested")
        try Data([7]).write(to: nested)
        let childMode = try FilePermissions.read(nested).mode
        let previous = try FilePermissions.read(folder).mode
        let receipt = try FilePermissions.preview(urls: [folder], mode: 0o700).execute()
        XCTAssertEqual(try FilePermissions.read(nested).mode, childMode)
        _ = try OperationPlan(operations: receipt).execute()
        XCTAssertEqual(try FilePermissions.read(folder).mode, previous)
    }
    func testACLIsPreservedAndExternalACLChangeBlocksUndo() throws {
        let file = root.appendingPathComponent("acl-file")
        try Data("unchanged".utf8).write(to: file); chmod(file.path, 0o644)
        func addACL(_ rule: String) throws {
            let process = Process(); process.executableURL = URL(fileURLWithPath: "/bin/chmod")
            process.arguments = ["+a", rule, file.path]
            try process.run(); process.waitUntilExit(); XCTAssertEqual(process.terminationStatus, 0)
        }
        try addACL("everyone allow read")
        let before = try FilePermissions.read(file)
        XCTAssertNotNil(before.acl)
        let undo = try FilePermissions.preview(urls: [file], mode: 0o600).execute()
        XCTAssertEqual(try FilePermissions.read(file).acl, before.acl)
        try addACL("everyone allow write")
        XCTAssertThrowsError(try OperationPlan(operations: undo).execute())
        XCTAssertEqual(try FilePermissions.read(file).mode, 0o600)
        XCTAssertEqual(try Data(contentsOf: file), Data("unchanged".utf8))
        XCTAssertThrowsError(try FilePermissions.preview(urls: [root], mode: 0o400))
    }
    func testRefusesLinksSpecialBitsAndChangedPermissions() throws {
        let file = root.appendingPathComponent("file"), link = root.appendingPathComponent("link")
        try Data([3]).write(to: file); chmod(file.path, 0o644)
        let plan = try FilePermissions.preview(urls: [file], mode: 0o600)
        chmod(file.path, 0o640)
        XCTAssertThrowsError(try plan.execute())
        let undo = try FilePermissions.preview(urls: [file], mode: 0o600).execute()
        chmod(file.path, 0o400)
        XCTAssertThrowsError(try OperationPlan(operations: undo).execute())
        chmod(file.path, 0o644)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertThrowsError(try FilePermissions.preview(urls: [link], mode: 0o600))
        XCTAssertThrowsError(try FilePermissions.preview(urls: [file], mode: 0o4777))
        chmod(file.path, 0o4644)
        XCTAssertThrowsError(try FilePermissions.preview(urls: [file], mode: 0o600))
        chmod(file.path, 0o644)
        try FileManager.default.linkItem(at: file, to: root.appendingPathComponent("hard"))
        XCTAssertThrowsError(try FilePermissions.preview(urls: [file], mode: 0o600))
        XCTAssertEqual(try Data(contentsOf: file), Data([3]))
    }
}
