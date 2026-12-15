import XCTest
@testable import FinderBreckCore

final class CopyEstimateTests: XCTestCase {
    func testEstimateCountsHiddenDataWithoutFollowingLinksAndCancels() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: false)
        try Data(repeating: 1, count: 19).write(to: source.appendingPathComponent(".hidden"))
        try Data(repeating: 2, count: 31).write(to: source.appendingPathComponent("visible"))
        try FileManager.default.createSymbolicLink(at: source.appendingPathComponent("loop"), withDestinationURL: source)
        let plan = OperationPlan(operations: [.copy(source: source, destination: root.appendingPathComponent("out")), .createFile(root.appendingPathComponent("empty"))])
        XCTAssertEqual(try CopyEstimate.bytes(in: plan), 50)
        XCTAssertThrowsError(try CopyEstimate.bytes(in: plan, isCancelled: { true }))
        XCTAssertNil(try CopyEstimate.bytes(in: OperationPlan(operations: [.move(source: source, destination: root.appendingPathComponent("move"))])))
        XCTAssertNil(try CopyEstimate.bytes(in: OperationPlan(operations: [.copy(source: root.appendingPathComponent("missing"), destination: root.appendingPathComponent("out"))])))
    }
    @MainActor func testQueuePersistsEstimatedAndCopiedBytes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("data"), destination = root.appendingPathComponent("copy"), journal = root.appendingPathComponent("journal.json")
        try Data(repeating: 3, count: 4096).write(to: source)
        let queue = TransferQueue(journalURL: journal)
        let job = queue.enqueue(OperationPlan(operations: [.copy(source: source, destination: destination)]), label: "Copy")
        for _ in 0..<300 { if job.finished { break }; try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(job.finished); XCTAssertEqual(job.completedCount, 1)
        XCTAssertEqual(job.estimatedCopyBytes, 4096); XCTAssertEqual(job.bytesCopied, 4096)
        let recovered = try XCTUnwrap(TransferQueue(journalURL: journal).jobs.first)
        XCTAssertEqual(recovered.estimatedCopyBytes, 4096); XCTAssertEqual(recovered.bytesCopied, 4096)
    }
}
