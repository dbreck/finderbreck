import XCTest
@testable import FinderBreckCore

final class SyncTests: XCTestCase {
    var root: URL!
    var trashArtifacts: [URL] = []
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderBreckSync-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        for url in trashArtifacts { try? FileManager.default.removeItem(at: url) }
        try FileManager.default.removeItem(at: root)
    }
    func folder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    func file(_ name: String, _ value: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data(value.utf8).write(to: url); return url
    }
    func track(_ receipts: [FileOperation]) {
        trashArtifacts += receipts.compactMap { operation in
            guard let source = operation.source, !source.path.hasPrefix(root.path + "/") else { return nil }
            return source
        }
    }
    func testUpdateBothCopiesEachDirectionAndRestoresReplacements() throws {
        let a = try folder("a"), b = try folder("b")
        _ = try folder("a/left/sub"); _ = try file("a/left/sub/data", "left")
        _ = try folder("b/right/sub"); _ = try file("b/right/sub/data", "right")
        let oldA = try file("a/shared", "old"), newB = try file("b/shared", "new")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1000)], ofItemAtPath: oldA.path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 2000)], ofItemAtPath: newB.path)
        let preview = try FolderSync.preview(source: a, destination: b, mode: .updateBoth)
        XCTAssertTrue(preview.blockers.isEmpty); XCTAssertEqual(preview.copied, 2)
        XCTAssertEqual(preview.replaced, 1); XCTAssertEqual(preview.trashed, 0)
        let receipts = try preview.plan.execute(); track(receipts)
        XCTAssertEqual(try String(contentsOf: oldA), "new")
        XCTAssertEqual(try String(contentsOf: b.appendingPathComponent("left/sub/data")), "left")
        XCTAssertEqual(try String(contentsOf: a.appendingPathComponent("right/sub/data")), "right")
        let redo = try OperationPlan(operations: receipts.reversed()).execute(); track(redo)
        XCTAssertEqual(try String(contentsOf: oldA), "old")
        XCTAssertFalse(FileSafety.exists(a.appendingPathComponent("right")))
        XCTAssertFalse(FileSafety.exists(b.appendingPathComponent("left")))
    }
    func testUpdateBothBlocksEqualDateDifferencesAndHonorsFilters() throws {
        let a = try folder("a"), b = try folder("b")
        let left = try file("a/conflict.txt", "aaa"), right = try file("b/conflict.txt", "bbb")
        for url in [left, right] { try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1000)], ofItemAtPath: url.path) }
        XCTAssertEqual(try FolderSync.preview(source: a, destination: b, mode: .updateBoth).blockers.count, 1)
        _ = try folder("a/sub"); _ = try folder("b/other")
        _ = try file("a/sub/yes.txt", "yes"); _ = try file("a/sub/no.log", "no")
        _ = try file("b/other/right.txt", "right")
        let preview = try FolderSync.preview(source: a, destination: b, mode: .updateBoth, filter: .init(include: ["*.txt"], exclude: ["conflict.txt"]))
        XCTAssertTrue(preview.blockers.isEmpty)
        let undo = try preview.plan.execute(); track(undo)
        XCTAssertTrue(FileSafety.exists(b.appendingPathComponent("sub/yes.txt")))
        XCTAssertFalse(FileSafety.exists(b.appendingPathComponent("sub/no.log")))
        XCTAssertTrue(FileSafety.exists(a.appendingPathComponent("other/right.txt")))
        XCTAssertEqual(try String(contentsOf: left), "aaa"); XCTAssertEqual(try String(contentsOf: right), "bbb")
    }
    func testMirrorCopiesWholeSubtreesReplacesAndUndoRestores() throws {
        let a = try folder("a"), b = try folder("b")
        _ = try folder("a/new/sub"); _ = try file("a/new/sub/data", "nested")
        _ = try folder("b/extra/sub"); _ = try file("b/extra/sub/data", "extra")
        let source = try file("a/shared", "source"), target = try file("b/shared", "before")
        let preview = try FolderSync.preview(source: a, destination: b, mode: .mirror)
        XCTAssertEqual(preview.copied, 1); XCTAssertEqual(preview.replaced, 1); XCTAssertEqual(preview.trashed, 1)
        let undo = try preview.plan.execute(); track(undo)
        XCTAssertEqual(try String(contentsOf: target), "source")
        XCTAssertEqual(try String(contentsOf: source), "source")
        XCTAssertEqual(try String(contentsOf: b.appendingPathComponent("new/sub/data")), "nested")
        XCTAssertFalse(FileSafety.exists(b.appendingPathComponent("extra")))
        let redo = try OperationPlan(operations: undo.reversed()).execute(); track(redo)
        XCTAssertEqual(try String(contentsOf: target), "before")
        XCTAssertEqual(try String(contentsOf: b.appendingPathComponent("extra/sub/data")), "extra")
        XCTAssertFalse(FileSafety.exists(b.appendingPathComponent("new")))
    }
    func testUpdateKeepsNewerDestinationAndExtras() throws {
        let a = try folder("a"), b = try folder("b")
        let old = try file("a/shared", "older"), newer = try file("b/shared", "newer")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: old.path)
        _ = try file("b/extra", "keep")
        let preview = try FolderSync.preview(source: a, destination: b, mode: .update)
        XCTAssertTrue(preview.plan.operations.isEmpty); XCTAssertEqual(preview.skipped.count, 2)
        XCTAssertEqual(try String(contentsOf: newer), "newer")
    }
    func testReplacementRefusesStalePreviewAndStaleUndo() throws {
        _ = try folder("a"); _ = try folder("b")
        let a = try file("a/file", "new"), b = try file("b/file", "old")
        func plan() throws -> OperationPlan { .init(operations: [.replace(source: a, destination: b, sourceStamp: try FileStamp(url: a), destinationStamp: try FileStamp(url: b))]) }
        let stale = try plan()
        try Data("external edit".utf8).write(to: b)
        XCTAssertThrowsError(try stale.execute())
        XCTAssertEqual(try String(contentsOf: b), "external edit")
        let undo = try plan().execute(); track(undo)
        try Data("edit after sync".utf8).write(to: b)
        XCTAssertThrowsError(try OperationPlan(operations: undo).execute())
        XCTAssertEqual(try String(contentsOf: b), "edit after sync")
        XCTAssertThrowsError(try OperationPlan(operations: [.replace(source: a, destination: a, sourceStamp: FileStamp(url: a), destinationStamp: FileStamp(url: a))]).validate())
    }
    func testTypeConflictsBlockAndOverlappingRootsRefused() throws {
        let a = try folder("a"), b = try folder("b")
        _ = try folder("a/conflict"); _ = try file("b/conflict", "keep")
        XCTAssertFalse(try FolderSync.preview(source: a, destination: b, mode: .mirror).blockers.isEmpty)
        XCTAssertThrowsError(try FolderSync.preview(source: root, destination: a, mode: .mirror))
    }
    func testEmptyFileAndLinkHaveUndoReceipts() throws {
        let empty = root.appendingPathComponent("empty"), link = root.appendingPathComponent("link")
        let receipt = try OperationPlan(operations: [.createFile(empty)]).execute()
        XCTAssertEqual(try Data(contentsOf: empty).count, 0)
        let linkReceipt = try OperationPlan(operations: [.symbolicLink(source: empty, destination: link)]).execute()
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), empty.path)
        track(try OperationPlan(operations: linkReceipt + receipt).execute())
        XCTAssertFalse(FileSafety.exists(empty)); XCTAssertFalse(FileSafety.exists(link))
    }
    func testScopedMirrorCreatesOnlyIncludedFilesAndRetainsExcludedItems() throws {
        let a = try folder("a"), b = try folder("b")
        _ = try folder("a/nested/deeper"); _ = try folder("a/excluded")
        _ = try file("a/nested/deeper/include.txt", "included")
        _ = try file("a/nested/deeper/private.bin", "excluded by include")
        _ = try file("a/excluded/secret.txt", "excluded subtree")
        _ = try folder("b/extra")
        _ = try file("b/extra/remove.txt", "remove")
        _ = try file("b/extra/preserve.bin", "preserve")
        let filter = SyncFilter(include: ["*.txt"], exclude: ["excluded"])
        let preview = try FolderSync.preview(source: a, destination: b, mode: .mirror, filter: filter)
        XCTAssertTrue(preview.blockers.isEmpty)
        let undo = try preview.plan.execute(); track(undo)
        XCTAssertEqual(try String(contentsOf: b.appendingPathComponent("nested/deeper/include.txt")), "included")
        XCTAssertFalse(FileSafety.exists(b.appendingPathComponent("nested/deeper/private.bin")))
        XCTAssertFalse(FileSafety.exists(b.appendingPathComponent("excluded")))
        XCTAssertFalse(FileSafety.exists(b.appendingPathComponent("extra/remove.txt")))
        XCTAssertEqual(try String(contentsOf: b.appendingPathComponent("extra/preserve.bin")), "preserve")
        let redo = try OperationPlan(operations: undo.reversed()).execute(); track(redo)
        XCTAssertFalse(FileSafety.exists(b.appendingPathComponent("nested")))
        XCTAssertEqual(try String(contentsOf: b.appendingPathComponent("extra/remove.txt")), "remove")
    }
    func testScopedUndoRefusesNewUnrelatedChild() throws {
        let a = try folder("a"), b = try folder("b")
        _ = try folder("a/nested"); _ = try file("a/nested/one.txt", "one")
        let preview = try FolderSync.preview(source: a, destination: b, mode: .update, filter: .init(include: ["*.txt"]))
        let undo = try preview.plan.execute(); track(undo)
        _ = try file("b/nested/new-user-file", "preserve")
        XCTAssertThrowsError(try OperationPlan(operations: undo.reversed()).execute())
        XCTAssertTrue(FileSafety.exists(b.appendingPathComponent("nested/one.txt")))
        XCTAssertEqual(try String(contentsOf: b.appendingPathComponent("nested/new-user-file")), "preserve")
    }
    func testGlobScopeAndLiteralCharacters() {
        XCTAssertTrue(SyncFilter.matches("*.txt", path: "a/b/file.txt"))
        XCTAssertFalse(SyncFilter.matches("*.txt", path: "a/b/file.TXT"))
        XCTAssertTrue(SyncFilter.matches("**/file?.txt", path: "file1.txt"))
        XCTAssertTrue(SyncFilter.matches("**/file?.txt", path: "a/b/file1.txt"))
        XCTAssertFalse(SyncFilter.matches("a/*.txt", path: "a/b/file.txt"))
        XCTAssertTrue(SyncFilter.matches("a/[literal].txt", path: "a/[literal].txt"))
    }

}
