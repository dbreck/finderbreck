import XCTest
@testable import FinderBreckCore

final class MergeConflictTests: XCTestCase {
    func testNestedChoicesAndUndoPreserveSkippedFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let left = root.appendingPathComponent("left"), right = root.appendingPathComponent("right")
        for folder in [left, right] { try FileManager.default.createDirectory(at: folder.appendingPathComponent("nested"), withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: root) }
        let names = ["replace", "skip", "both"]
        for name in names {
            try Data(("new " + name).utf8).write(to: left.appendingPathComponent("nested/" + name))
            try Data(("old " + name).utf8).write(to: right.appendingPathComponent("nested/" + name))
        }
        let sources = names.map { left.appendingPathComponent("nested/" + $0) }
        XCTAssertEqual(Set(try FolderMerge.conflicts(left: left, right: right).map(FileSafety.targetKey)), Set(sources.map(FileSafety.targetKey)))
        let choices: [String: ConflictPolicy] = [sources[0].path: .replace, sources[1].path: .skip, sources[2].path: .keepBoth]
        let preview = try FolderMerge.preview(left: left, right: right, policy: .stop, overrides: choices)
        XCTAssertEqual(preview.skipped.map(FileSafety.targetKey), [FileSafety.targetKey(sources[1])]); XCTAssertEqual(preview.plan.operations.count, 2)
        let undo = try preview.plan.execute()
        XCTAssertEqual(try String(contentsOf: right.appendingPathComponent("nested/replace")), "new replace")
        XCTAssertEqual(try String(contentsOf: right.appendingPathComponent("nested/skip")), "old skip")
        XCTAssertEqual(try String(contentsOf: right.appendingPathComponent("nested/both")), "old both")
        XCTAssertEqual(try String(contentsOf: right.appendingPathComponent("nested/both 2")), "new both")
        let redo = try OperationPlan(operations: undo.reversed()).execute()
        defer { for operation in undo + redo { if let url = operation.source, !url.path.hasPrefix(root.path + "/") { try? FileManager.default.removeItem(at: url) } } }
        XCTAssertEqual(try String(contentsOf: right.appendingPathComponent("nested/replace")), "old replace")
        XCTAssertFalse(FileSafety.exists(right.appendingPathComponent("nested/both 2")))
    }
}
