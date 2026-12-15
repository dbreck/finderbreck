import XCTest
@testable import FinderBreckCore

final class FileEngineTests: XCTestCase {
    var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderBreckTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    @discardableResult func file(_ path: String, _ content: String = "fixture") throws -> URL {
        let url = root.appendingPathComponent(path)
        try Data(content.utf8).write(to: url)
        return url
    }
    @discardableResult func directory(_ path: String) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testListingSortsFoldersAndIncludesHiddenOnlyOnRequest() throws {
        try file("a.txt"); try file(".secret"); try directory("z-folder")
        XCTAssertEqual(try FileBrowser.listDirectory(at: root).map(\.name), ["z-folder", "a.txt"])
        XCTAssertEqual(try FileBrowser.listDirectory(at: root, includeHidden: true).count, 3)
    }

    func testCopyRefusesExistingAndDanglingSymlinkDestinations() throws {
        let source = try file("source", "original")
        let existing = try file("existing", "preserve")
        XCTAssertThrowsError(try OperationPlan(operations: [.copy(source: source, destination: existing)]).execute())
        XCTAssertEqual(try String(contentsOf: existing), "preserve")
        let dangling = root.appendingPathComponent("dangling")
        try FileManager.default.createSymbolicLink(atPath: dangling.path, withDestinationPath: root.appendingPathComponent("absent").path)
        XCTAssertThrowsError(try OperationPlan(operations: [.copy(source: source, destination: dangling)]).execute())
        XCTAssertTrue(try FileEntry(url: dangling).isSymlink)
    }

    func testDescendantProtectionResolvesParentSymlink() throws {
        let source = try directory("source/nested").deletingLastPathComponent()
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: source.appendingPathComponent("nested"))
        XCTAssertThrowsError(try OperationPlan(operations: [.copy(source: source, destination: alias.appendingPathComponent("copy"))]).validate())
        XCTAssertThrowsError(try OperationPlan(operations: [.move(source: source, destination: source)]).validate())
    }

    func testBatchRenameCollisionIsDetectedBeforeAnyWrites() throws {
        let one = try file("a.txt"), two = try file("aa.txt")
        let plan = BatchRename.preview(urls: [one, two], rule: .init(replacing: "a", replacement: ""))
        XCTAssertEqual(plan.operations.count, 2)
        XCTAssertThrowsError(try plan.execute())
        XCTAssertTrue(FileManager.default.fileExists(atPath: one.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: two.path))
    }

    func testInvalidBatchNamesAndExistingTargetsAreRejected() throws {
        let source = try file("item")
        try file("new-item")
        XCTAssertThrowsError(try BatchRename.preview(urls: [source], rule: .init(prefix: "new-")).validate())
        XCTAssertThrowsError(try BatchRename.preview(urls: [source], rule: .init(prefix: "../")).validate())
        XCTAssertTrue(BatchRename.preview(urls: [source], rule: .init()).operations.isEmpty)
    }

    func testCopyMoveRenameAndCreateDirectory() throws {
        let source = try file("source", "contents")
        let copy = root.appendingPathComponent("copy")
        try OperationPlan(operations: [.copy(source: source, destination: copy)]).execute()
        XCTAssertEqual(try String(contentsOf: copy), "contents")
        try OperationPlan(operations: [.rename(source: copy, newName: "renamed")]).execute()
        let folder = root.appendingPathComponent("folder")
        try OperationPlan(operations: [.createDirectory(folder)]).execute()
        try OperationPlan(operations: [.move(source: root.appendingPathComponent("renamed"), destination: folder.appendingPathComponent("moved"))]).execute()
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("moved").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertThrowsError(try OperationPlan(operations: [.createDirectory(folder)]).execute())
    }

    func testFolderComparisonMetadataTypesAndSymlinkBoundaries() throws {
        let left = try directory("left"), right = try directory("right")
        try directory("left/sub"); try directory("right/sub")
        let a = try file("left/sub/equal", "same"), b = try file("right/sub/equal", "same")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: a.path)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: b.path)
        try file("left/changed", "a"); try file("right/changed", "longer")
        try file("left/only-left"); try file("right/only-right")
        try directory("left/conflict"); try file("right/conflict")
        for side in [left, right] {
            try FileManager.default.createSymbolicLink(atPath: side.appendingPathComponent("loop").path, withDestinationPath: side.path)
            try FileManager.default.createSymbolicLink(atPath: side.appendingPathComponent("broken").path, withDestinationPath: "/missing-finderbreck-fixture")
        }
        let rows = try FolderComparator.compare(left: left, right: right)
        let status = Dictionary(uniqueKeysWithValues: rows.map { ($0.relativePath, $0.status) })
        XCTAssertEqual(status["sub/equal"], .same)
        XCTAssertEqual(status["changed"], .different)
        XCTAssertEqual(status["only-left"], .leftOnly)
        XCTAssertEqual(status["only-right"], .rightOnly)
        XCTAssertEqual(status["conflict"], .typeConflict)
        XCTAssertEqual(status["broken"], .same)
        XCTAssertEqual(status["loop"], .different)
        XCTAssertFalse(rows.contains { $0.relativePath.hasPrefix("loop/") })
    }
}
