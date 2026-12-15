import XCTest
import Darwin
@testable import FinderBreckCore

private final class ControlBox: @unchecked Sendable { var control: CopyControl!; var triggered = false }
final class ControlledCopyTests: XCTestCase {
    var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderBreckCopy-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    func testRecursiveCopyCountsBytesPreservesLinksAndRefusesCollision() throws {
        let source = root.appendingPathComponent("source"), destination = root.appendingPathComponent("destination")
        try FileManager.default.createDirectory(at: source.appendingPathComponent("nested"), withIntermediateDirectories: true)
        try Data(repeating: 17, count: 1_000_000).write(to: source.appendingPathComponent("one"))
        try Data(repeating: 29, count: 500_000).write(to: source.appendingPathComponent("nested/two"))
        try FileManager.default.createSymbolicLink(atPath: source.appendingPathComponent("link").path, withDestinationPath: "nested/two")
        let control = CopyControl()
        try ControlledCopy.copy(source: source, destination: destination, control: control)
        XCTAssertEqual(control.bytesCopied, 1_500_000)
        XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent("one")), try Data(contentsOf: source.appendingPathComponent("one")))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: destination.appendingPathComponent("link").path), "nested/two")
        XCTAssertThrowsError(try ControlledCopy.copy(source: source, destination: destination, control: CopyControl()))
        XCTAssertFalse(FileSafety.exists(destination.appendingPathComponent("source")))
    }
    func testNativeCopyPreservesRepresentativeMetadata() throws {
        let source = root.appendingPathComponent("source"), destination = root.appendingPathComponent("destination")
        try Data("metadata fixture".utf8).write(to: source)
        let date = Date(timeIntervalSince1970: 123456789)
        try FileManager.default.setAttributes([.posixPermissions: 0o640, .modificationDate: date], ofItemAtPath: source.path)
        let name = "com.clearph.finderbreck.qa", data = Data("attribute bytes".utf8)
        let status = source.path.withCString { path in name.withCString { key in data.withUnsafeBytes { buffer in setxattr(path, key, buffer.baseAddress, buffer.count, 0, 0) } } }
        XCTAssertEqual(status, 0)
        try ControlledCopy.copy(source: source, destination: destination, control: CopyControl())
        let attributes = try FileManager.default.attributesOfItem(atPath: destination.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o640)
        XCTAssertEqual(attributes[.modificationDate] as? Date, date)
        var copied = Data(count: data.count)
        let count = destination.path.withCString { path in name.withCString { key in copied.withUnsafeMutableBytes { buffer in getxattr(path, key, buffer.baseAddress, buffer.count, 0, 0) } } }
        XCTAssertEqual(count, data.count); XCTAssertEqual(copied, data)
    }
    func testCancellationDuringDataCopyLeavesSourceAndExplicitPartialDestination() throws {
        let source = root.appendingPathComponent("source"), destination = root.appendingPathComponent("destination")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let sourceFile = source.appendingPathComponent("data")
        try Data(repeating: 31, count: 32 * 1024 * 1024).write(to: sourceFile)
        let box = ControlBox()
        box.control = CopyControl { bytes, _ in if bytes > 0 { box.control.cancel() } }
        XCTAssertThrowsError(try ControlledCopy.copy(source: source, destination: destination, control: box.control)) { error in
            XCTAssertEqual((error as NSError).code, Int(ECANCELED))
        }
        XCTAssertTrue(box.control.isCancelled); XCTAssertGreaterThan(box.control.bytesCopied, 0)
        XCTAssertEqual(try FileEntry(url: sourceFile).size, 32 * 1024 * 1024)
        XCTAssertTrue(FileSafety.exists(destination))
        XCTAssertThrowsError(try ControlledCopy.copy(source: source, destination: destination, control: CopyControl()))
    }
    func testPauseStopsReportedProgressUntilResume() async throws {
        let source = root.appendingPathComponent("source"), destination = root.appendingPathComponent("destination")
        try Data(repeating: 41, count: 16 * 1024 * 1024).write(to: source)
        let started = expectation(description: "copy reached first data callback")
        let box = ControlBox()
        box.control = CopyControl { bytes, _ in
            if bytes > 0 && !box.triggered { box.triggered = true; box.control.setPaused(true); started.fulfill() }
        }
        let task = Task.detached { try ControlledCopy.copy(source: source, destination: destination, control: box.control) }
        await fulfillment(of: [started], timeout: 3)
        let bytes = box.control.bytesCopied
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(box.control.bytesCopied, bytes)
        box.control.setPaused(false)
        try await task.value
        XCTAssertEqual(box.control.bytesCopied, 16 * 1024 * 1024)
        XCTAssertEqual(try Data(contentsOf: destination), try Data(contentsOf: source))
    }
}
