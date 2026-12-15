import XCTest
@testable import FinderBreckCore

final class AliasTests: XCTestCase {
    func testAliasResolvesFileAndFolderAndUndoPreservesTargets() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("data.txt"), folder = root.appendingPathComponent("folder")
        try Data("original".utf8).write(to: file)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let plan = try FinderAlias.preview(sources: [file, folder])
        let decoded = try JSONDecoder().decode(OperationPlan.self, from: JSONEncoder().encode(plan))
        let undo = try decoded.execute()
        for (source, operation) in zip([file, folder], plan.operations) {
            let alias = operation.destination
            XCTAssertEqual(try alias.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile, true)
            XCTAssertEqual(try FinderAlias.resolveIfAlias(alias)?.standardizedFileURL, source.standardizedFileURL)
        }
        XCTAssertNil(try FinderAlias.resolveIfAlias(file))
        XCTAssertThrowsError(try FinderAlias.resolveIfAlias(root.appendingPathComponent("missing")))
        XCTAssertThrowsError(try FinderAlias.preview(sources: [file]))
        let redo = try OperationPlan(operations: undo).execute()
        defer { for operation in redo { if let url = operation.source { try? FileManager.default.removeItem(at: url) } } }
        XCTAssertEqual(try String(contentsOf: file), "original")
        XCTAssertTrue(FileSafety.exists(folder))
        XCTAssertFalse(FileSafety.exists(plan.operations[0].destination))
    }
    func testAliasRefusesReplacedSourceAndSymlink() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("data"), link = root.appendingPathComponent("link")
        try Data("old".utf8).write(to: file)
        let plan = try FinderAlias.preview(sources: [file])
        try FileManager.default.moveItem(at: file, to: root.appendingPathComponent("old"))
        try Data("new".utf8).write(to: file)
        XCTAssertThrowsError(try plan.execute())
        XCTAssertFalse(FileSafety.exists(plan.operations[0].destination))
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertThrowsError(try FinderAlias.preview(sources: [link]))
    }
}
