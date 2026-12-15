import XCTest
@testable import FinderBreckCore

final class QueueRecoveryTests: XCTestCase {
    var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderBreckRecovery-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    @MainActor func waitFor(_ predicate: @escaping () -> Bool) async throws {
        for _ in 0..<200 { if predicate() { return }; try await Task.sleep(for: .milliseconds(10)) }
        XCTFail("Queue did not finish")
    }
    @MainActor func testCompletedMoveHistoryAndGuardedUndoSurviveRecreation() async throws {
        let journal = root.appendingPathComponent("queue.json"), source = root.appendingPathComponent("source"), destination = root.appendingPathComponent("destination")
        try Data("data".utf8).write(to: source)
        let queue = TransferQueue(journalURL: journal)
        let job = queue.enqueue(.init(operations: [.move(source: source, destination: destination)]), label: "Move")
        try await waitFor { job.finished }
        XCTAssertNil(queue.persistenceError)
        let restored = TransferQueue(journalURL: journal)
        XCTAssertEqual(restored.jobs.count, 1); XCTAssertTrue(restored.jobs[0].recovered)
        XCTAssertEqual(restored.jobs[0].states, [.completed])
        restored.undoMoves(restored.jobs[0])
        try await waitFor { !restored.hasPending }
        XCTAssertEqual(try String(contentsOf: source), "data")
        XCTAssertFalse(FileSafety.exists(destination))
        let again = TransferQueue(journalURL: journal)
        XCTAssertEqual(again.jobs.count, 2); XCTAssertTrue(again.jobs[0].undoSubmitted)
        again.clearFinished()
        XCTAssertTrue(TransferQueue(journalURL: journal).jobs.isEmpty)
    }
    @MainActor func testInterruptedCopyDoesNotReplayAndRetryRefusesPartialDestination() async throws {
        let journal = root.appendingPathComponent("queue.json"), source = root.appendingPathComponent("source"), destination = root.appendingPathComponent("destination")
        try Data("source".utf8).write(to: source); try Data("partial".utf8).write(to: destination)
        let job = TransferJob(plan: .init(operations: [.copy(source: source, destination: destination)]), label: "Interrupted")
        job.states = [.running]
        try JSONEncoder().encode(QueueJournal(version: 1, jobs: [QueueJobRecord(job)])).write(to: journal)
        let restored = TransferQueue(journalURL: journal)
        XCTAssertFalse(restored.hasPending); XCTAssertFalse(restored.working)
        XCTAssertEqual(restored.jobs[0].states, [.failed])
        XCTAssertEqual(try String(contentsOf: destination), "partial")
        let retry = try XCTUnwrap(restored.retryRemaining(restored.jobs[0]))
        try await waitFor { retry.finished }
        XCTAssertEqual(retry.states, [.failed]); XCTAssertEqual(try String(contentsOf: destination), "partial")
    }
    @MainActor func testUnreadableJournalBlocksExecutionAndPreservesEvidence() async throws {
        let journal = root.appendingPathComponent("queue.json"), destination = root.appendingPathComponent("new")
        let original = Data("invalid journal".utf8); try original.write(to: journal)
        let queue = TransferQueue(journalURL: journal)
        XCTAssertNotNil(queue.persistenceError)
        let job = queue.enqueue(.init(operations: [.createFile(destination)]), label: "Must not run")
        try await waitFor { job.finished }
        XCTAssertEqual(job.states, [.failed]); XCTAssertFalse(FileSafety.exists(destination))
        XCTAssertEqual(try Data(contentsOf: journal), original)
    }
}
