import XCTest
import Darwin
@testable import FinderBreckCore

final class BackupFingerprintTests: XCTestCase {
    func testBackupAllowsTimestampOnlyChangeButRejectsDataAndMetadataEdits() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("backup")
        try Data("original".utf8).write(to: file)
        let fingerprint = try BackupFingerprint(url: file)
        let stamp = try FileStamp.backup(url: file, fingerprint: fingerprint)
        XCTAssertEqual(chmod(file.path, 0o644), 0)
        XCTAssertTrue(try stamp.matches(file))
        func restoreModifiedTime() throws {
            var times = [timespec(tv_sec: stamp.modifiedSeconds, tv_nsec: stamp.modifiedNanos), timespec(tv_sec: stamp.modifiedSeconds, tv_nsec: stamp.modifiedNanos)]
            XCTAssertEqual(utimensat(AT_FDCWD, file.path, &times, 0), 0)
            XCTAssertEqual(try FileStamp(url: file).modifiedNanos, stamp.modifiedNanos)
        }
        try Data("tampered".utf8).write(to: file)
        try restoreModifiedTime()
        XCTAssertFalse(try stamp.matches(file))
        try Data("original".utf8).write(to: file)
        try restoreModifiedTime()
        let metadataStamp = try FileStamp.backup(url: file, fingerprint: BackupFingerprint(url: file))
        let bytes = Data("changed".utf8)
        let status = bytes.withUnsafeBytes { setxattr(file.path, "com.clearph.finderbreck.qa", $0.baseAddress, bytes.count, 0, 0) }
        XCTAssertEqual(status, 0); XCTAssertFalse(try metadataStamp.matches(file))
    }
    func testReplacementUndoSurvivesBackupTimestampRefresh() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source"), destination = root.appendingPathComponent("unique-\(UUID()).txt")
        try Data("new".utf8).write(to: source); try Data("old".utf8).write(to: destination)
        let plan = OperationPlan(operations: [.replace(source: source, destination: destination, sourceStamp: try FileStamp(url: source), destinationStamp: try FileStamp(url: destination))])
        let undo = try plan.execute()
        let backup = try XCTUnwrap(undo.first?.source)
        defer { try? FileManager.default.removeItem(at: backup) }
        XCTAssertEqual(chmod(backup.path, 0o644), 0)
        XCTAssertEqual(chmod(destination.path, 0o644), 0)
        let saved = try JSONDecoder().decode(OperationPlan.self, from: JSONEncoder().encode(OperationPlan(operations: undo)))
        let redo = try saved.execute()
        defer { for operation in redo { if let url = operation.source { try? FileManager.default.removeItem(at: url) } } }
        XCTAssertEqual(try String(contentsOf: destination), "old")
        XCTAssertEqual(try String(contentsOf: source), "new")
    }
}
