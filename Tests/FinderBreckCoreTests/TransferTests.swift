import XCTest
@testable import FinderBreckCore

final class TransferTests: XCTestCase {
    var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderBreckQueue-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    func folder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true); return url
    }
    func file(_ name: String, text: String = "fixture") throws -> URL {
        let url = root.appendingPathComponent(name); try Data(text.utf8).write(to: url); return url
    }
    func testConflictChoicesPreserveExistingAndReserveBatchNames() throws {
        let a = try folder("a"), b = try folder("b"), destination = try folder("destination")
        let one = try file("a/report.txt", text: "first"), two = try file("b/report.txt", text: "second")
        _ = (a, b)
        let original = try file("destination/report.txt", text: "preserve")
        XCTAssertThrowsError(try TransferPreview.make(sources: [one], destination: destination, move: false, policy: .stop))
        let skip = try TransferPreview.make(sources: [one], destination: destination, move: false, policy: .skip)
        XCTAssertEqual(skip.skipped, [one]); XCTAssertTrue(skip.plan.operations.isEmpty)
        let both = try TransferPreview.make(sources: [one, two], destination: destination, move: false, policy: .keepBoth)
        XCTAssertEqual(both.plan.operations.map { $0.destination.lastPathComponent }, ["report 2.txt", "report 3.txt"])
        try both.plan.execute()
        XCTAssertEqual(try String(contentsOf: original), "preserve")
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("report 3.txt")), "second")
    }
    func testPerItemConflictsReplaceSkipAndKeepBoth() throws {
        _ = try folder("source"); let destination = try folder("destination")
        let replace = try file("source/replace", text: "new"), skip = try file("source/skip", text: "skip source"), both = try file("source/both", text: "second")
        let old = try file("destination/replace", text: "old")
        _ = try file("destination/skip", text: "keep"); _ = try file("destination/both", text: "first")
        let preview = try TransferPreview.make(sources: [replace, skip, both], destination: destination, move: false, policy: .stop,
            overrides: [replace.path: .replace, skip.path: .skip, both.path: .keepBoth])
        XCTAssertEqual(preview.skipped, [skip]); XCTAssertEqual(preview.plan.operations.count, 2)
        let receipts = try preview.plan.execute()
        XCTAssertEqual(try String(contentsOf: old), "new")
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("skip")), "keep")
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("both 2")), "second")
        let reverse = try OperationPlan(operations: receipts.reversed()).execute()
        XCTAssertEqual(try String(contentsOf: old), "old")
        for receipt in receipts + reverse {
            if let source = receipt.source, !source.path.hasPrefix(root.path + "/") { try? FileManager.default.removeItem(at: source) }
        }
    }
    func testReplacementRefusesMovesFoldersAndSameSource() throws {
        let source = try file("file"), destination = try folder("destination")
        _ = try file("destination/file")
        XCTAssertThrowsError(try TransferPreview.make(sources: [source], destination: destination, move: true, policy: .replace))
        XCTAssertThrowsError(try TransferPreview.make(sources: [source], destination: root, move: false, policy: .replace))
        let dir = try folder("tree"); _ = try folder("destination/tree")
        XCTAssertThrowsError(try TransferPreview.make(sources: [dir], destination: destination, move: false, policy: .replace))
    }
    func testPreviewRevalidatedAfterExternalCollision() throws {
        let source = try file("source"), destination = try folder("destination")
        let preview = try TransferPreview.make(sources: [source], destination: destination, move: false, policy: .stop)
        let existing = try file("destination/source", text: "external")
        XCTAssertThrowsError(try preview.plan.execute())
        XCTAssertEqual(try String(contentsOf: existing), "external")
    }
    @MainActor func testQueuePauseFIFOAndCancelPendingWithoutWrites() async throws {
        let source = try file("source"), destination = try folder("destination")
        let queue = TransferQueue()
        let first = queue.enqueue(.init(operations: [.copy(source: source, destination: destination.appendingPathComponent("first"))]), label: "First", paused: true)
        let second = queue.enqueue(.init(operations: [.copy(source: source, destination: destination.appendingPathComponent("second"))]), label: "Second")
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("second").path))
        XCTAssertEqual(first.states, [.pending])
        queue.cancel(first)
        try await waitUntil { second.finished }
        XCTAssertEqual(first.states, [.cancelled]); XCTAssertEqual(second.states, [.completed])
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("first").path))
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("second")), "fixture")
    }
    @MainActor func testQuickActionsPassAWaitingCopyUnlessTheyTouchItsFiles() async throws {
        let source = try file("source"), other = try file("other"), destination = try folder("destination")
        let queue = TransferQueue()
        let copy = queue.enqueue(.init(operations: [.copy(source: source, destination: destination.appendingPathComponent("copy"))]), label: "Copy", paused: true)
        let rename = queue.enqueue(.init(operations: [.rename(source: other, newName: "renamed")]), label: "Rename")
        let renamed = await rename.completion()
        XCTAssertTrue(renamed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("renamed").path))
        let risky = queue.enqueue(.init(operations: [.rename(source: destination, newName: "elsewhere")]), label: "Rename")
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(risky.states, [.pending], "The copy still needs this folder")
        queue.togglePause(copy)
        let finished = await risky.completion()
        XCTAssertTrue(finished); XCTAssertEqual(copy.states, [.completed])
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("elsewhere/copy").path))
    }
    @MainActor func testLargeJobsFinishOnRecordWithoutSavingEveryStep() async throws {
        let journal = root.appendingPathComponent("journal.json"), destination = try folder("destination")
        let sources = try (0..<400).map { try file("item-\($0)") }
        let queue = TransferQueue(journalURL: journal)
        let job = queue.enqueue(.init(operations: sources.map { .move(source: $0, destination: destination.appendingPathComponent($0.lastPathComponent)) }), label: "Move")
        let finished = await job.completion()
        XCTAssertTrue(finished); XCTAssertEqual(job.undoOperations.count, 400)
        let restored = TransferQueue(journalURL: journal).jobs[0]
        XCTAssertEqual(restored.completedCount, 400); XCTAssertEqual(restored.undoOperations.count, 400)
    }
    @MainActor func testResumeAndFailedPreflightLeaveSourcesIntact() async throws {
        let source = try file("source"), destination = try folder("destination")
        let queue = TransferQueue()
        let job = queue.enqueue(.init(operations: [.move(source: source, destination: destination.appendingPathComponent("moved"))]), label: "Move")
        queue.togglePause(job)
        try await Task.sleep(for: .milliseconds(50))
        queue.togglePause(job)
        try await waitUntil { job.finished }
        XCTAssertEqual(job.states, [.completed])
        let other = try file("other")
        let failed = queue.enqueue(.init(operations: [.copy(source: other, destination: destination.appendingPathComponent("new")), .copy(source: other, destination: destination.appendingPathComponent("moved"))]), label: "Collision")
        try await waitUntil { failed.finished }
        XCTAssertEqual(failed.states, [.failed, .failed])
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("new").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
    }
    @MainActor func testUndoMoveRestoresOriginalPathAndPreservesEdits() async throws {
        let source = try file("source"), destination = root.appendingPathComponent("moved")
        let queue = TransferQueue()
        let job = queue.enqueue(.init(operations: [.move(source: source, destination: destination)]), label: "Move")
        try await waitUntil { job.finished }
        // In-place editing retains identity; undo moves those edits back with the item.
        try Data("edited".utf8).write(to: destination)
        queue.undoMoves(job)
        try await waitUntil { !queue.hasPending }
        XCTAssertEqual(try String(contentsOf: source), "edited")
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertEqual(queue.jobs.last?.states, [.completed])
    }
    @MainActor func testUndoRefusesReplacementAndOccupiedOriginal() async throws {
        let source = try file("source"), destination = root.appendingPathComponent("moved")
        let queue = TransferQueue()
        let job = queue.enqueue(.init(operations: [.move(source: source, destination: destination)]), label: "Move")
        try await waitUntil { job.finished }
        try FileManager.default.moveItem(at: destination, to: root.appendingPathComponent("saved-original"))
        _ = try file("moved", text: "replacement")
        queue.undoMoves(job)
        try await waitUntil { !queue.hasPending }
        XCTAssertEqual(queue.jobs.last?.states, [.failed])
        XCTAssertEqual(try String(contentsOf: destination), "replacement")
        let identity = try FileIdentity(url: destination)
        _ = try file("source", text: "occupied")
        XCTAssertThrowsError(try OperationPlan(operations: [.undoMove(source: destination, destination: source, identity: identity)]).execute())
        XCTAssertEqual(try String(contentsOf: source), "occupied")
    }
    func testAdditiveMergeRecursesWithoutFollowingLinksOrReplacingFiles() throws {
        let left = try folder("left"), right = try folder("right")
        _ = try folder("left/shared"); _ = try folder("right/shared")
        _ = try file("left/shared/new", text: "new")
        _ = try file("left/shared/conflict", text: "source")
        let original = try file("right/shared/conflict", text: "keep")
        _ = try file("left/.hidden")
        try FileManager.default.createSymbolicLink(at: left.appendingPathComponent("loop"), withDestinationURL: left)
        let preview = try FolderMerge.preview(left: left, right: right, policy: .skip)
        XCTAssertEqual(preview.skipped.count, 1)
        try preview.plan.execute()
        XCTAssertEqual(try String(contentsOf: original), "keep")
        XCTAssertEqual(try String(contentsOf: right.appendingPathComponent("shared/new")), "new")
        XCTAssertTrue(try FileEntry(url: right.appendingPathComponent("loop")).isSymlink)
        XCTAssertTrue(FileManager.default.fileExists(atPath: right.appendingPathComponent(".hidden").path))
        XCTAssertThrowsError(try FolderMerge.preview(left: left, right: left.appendingPathComponent("shared"), policy: .skip))
    }
    func testMergePackageIsAtomicAndTypeConflictIsExplicit() throws {
        let left = try folder("left"), right = try folder("right")
        _ = try folder("left/Test.app/Contents"); _ = try folder("right/Test.app/Contents")
        _ = try file("left/Test.app/Contents/new")
        _ = try folder("left/type"); _ = try file("right/type", text: "keep")
        let preview = try FolderMerge.preview(left: left, right: right, policy: .skip)
        XCTAssertEqual(Set(preview.skipped.map(\.lastPathComponent)), ["Test.app", "type"])
        XCTAssertTrue(preview.plan.operations.isEmpty)
        XCTAssertThrowsError(try FolderMerge.preview(left: left, right: right, policy: .stop))
    }
    @MainActor func testRetryRefusesExistingDestinationThenSucceedsWithoutOverwrite() async throws {
        let source = try file("retry-source", text: "source")
        let destination = try file("retry-destination", text: "existing")
        let queue = TransferQueue()
        let first = queue.enqueue(.init(operations: [.copy(source: source, destination: destination)]), label: "Copy")
        try await waitUntil { first.finished }
        let refused = try XCTUnwrap(queue.retryRemaining(first))
        try await waitUntil { refused.finished }
        XCTAssertEqual(refused.states, [.failed])
        XCTAssertEqual(try String(contentsOf: destination), "existing")
        XCTAssertNil(queue.retryRemaining(first))
        try FileManager.default.removeItem(at: destination)
        let retried = try XCTUnwrap(queue.retryRemaining(refused))
        try await waitUntil { retried.finished }
        XCTAssertEqual(retried.states, [.completed])
        XCTAssertEqual(try String(contentsOf: destination), "source")
    }
    @MainActor func testRedoMoveUsesNewGuardedReceipt() async throws {
        let source = try file("redo-source"), destination = root.appendingPathComponent("redo-destination")
        let queue = TransferQueue()
        let original = queue.enqueue(.init(operations: [.move(source: source, destination: destination)]), label: "Move")
        try await waitUntil { original.finished }
        queue.undoMoves(original); try await waitUntil { !queue.hasPending }
        let undo = try XCTUnwrap(queue.jobs.last)
        XCTAssertEqual(undo.undoOperations.count, 1)
        queue.undoMoves(undo); try await waitUntil { !queue.hasPending }
        XCTAssertEqual(queue.jobs.last?.label, "Redo: Move")
        XCTAssertEqual(try String(contentsOf: destination), "fixture")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
    }
    func testContentComparisonDetectsEqualMetadataAndIgnoresTimestampOnlyDifferences() throws {
        let left = try folder("content-left"), right = try folder("content-right")
        let a = try file("content-left/value", text: "AAAA"), b = try file("content-right/value", text: "BBBB")
        let date = Date(timeIntervalSince1970: 1000)
        for url in [a, b] { try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path) }
        XCTAssertEqual(try FolderComparator.compare(left: left, right: right).first?.status, .same)
        XCTAssertEqual(try FolderComparator.compare(left: left, right: right, compareContents: true).first?.status, .different)
        try Data("AAAA".utf8).write(to: b)
        XCTAssertEqual(try FolderComparator.compare(left: left, right: right, compareContents: true).first?.status, .same)
        try FileManager.default.createSymbolicLink(at: left.appendingPathComponent("link"), withDestinationURL: left)
        try FileManager.default.createSymbolicLink(at: right.appendingPathComponent("link"), withDestinationURL: left)
        XCTAssertEqual(try FolderComparator.compare(left: left, right: right, compareContents: true).first { $0.relativePath == "link" }?.status, .same)
    }
    @MainActor func testCopyUndoMovesToTrashAndRedoRestoresEditedCopy() async throws {
        let source = try file("copy-undo-source"), destination = root.appendingPathComponent("copy-undo-destination")
        let queue = TransferQueue()
        let copy = queue.enqueue(.init(operations: [.copy(source: source, destination: destination)]), label: "Copy")
        try await waitUntil { copy.finished }
        try Data("edited copy".utf8).write(to: destination)
        queue.undoMoves(copy); try await waitUntil { !queue.hasPending }
        let undo = try XCTUnwrap(queue.jobs.last)
        XCTAssertEqual(undo.states, [.completed])
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertEqual(try String(contentsOf: source), "fixture")
        queue.undoMoves(undo); try await waitUntil { !queue.hasPending }
        XCTAssertEqual(try String(contentsOf: destination), "edited copy")
    }
    func testNewFolderUndoRefusesNonemptyFolder() throws {
        let directory = root.appendingPathComponent("new-folder")
        let receipts = try OperationPlan(operations: [.createDirectory(directory)]).execute()
        try Data("keep".utf8).write(to: directory.appendingPathComponent("added"))
        XCTAssertThrowsError(try OperationPlan(operations: receipts).execute())
        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent("added")), "keep")
    }
    func testTrashReceiptRestoresOriginalAndRefusesOccupiedPath() throws {
        let source = try file("trash-restore", text: "original")
        let receipts = try OperationPlan(operations: [.trash(source: source, identity: FileIdentity(url: source), requireEmpty: false)]).execute()
        XCTAssertEqual(receipts.count, 1)
        _ = try file("trash-restore", text: "new")
        XCTAssertThrowsError(try OperationPlan(operations: receipts).execute())
        XCTAssertEqual(try String(contentsOf: source), "new")
        try FileManager.default.removeItem(at: source)
        try OperationPlan(operations: receipts).execute()
        XCTAssertEqual(try String(contentsOf: source), "original")
    }
    @MainActor private func waitUntil(_ predicate: () -> Bool) async throws {
        for _ in 0..<200 { if predicate() { return }; try await Task.sleep(for: .milliseconds(10)) }
        XCTFail("Queue did not finish within timeout")
    }
    func testDirectoryObserverReportsExternalCreation() async throws {
        let changed = expectation(description: "Directory changed")
        changed.assertForOverFulfill = false
        let observer = DirectoryObserver(url: root) { changed.fulfill() }
        XCTAssertNotNil(observer)
        _ = try file("external")
        await fulfillment(of: [changed], timeout: 3)
        withExtendedLifetime(observer) {}
    }
}
