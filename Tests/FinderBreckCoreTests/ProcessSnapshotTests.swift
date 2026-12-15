import XCTest
@testable import FinderBreckCore

final class ProcessSnapshotTests: XCTestCase {
    func testParseKeepsSpacedCommandsAndValidatesNumbers() throws {
        let sample = " 123 1 501 12.5 2048 S /Applications/Example App.app/Contents/MacOS/Example App\n 456 123 0 0.0 0 Z zombie\n"
        let snapshot = try ProcessSnapshot.parse(Data(sample.utf8))
        XCTAssertEqual(snapshot.entries.count, 2)
        let first = snapshot.entries[0]
        XCTAssertEqual(first.pid, 123); XCTAssertEqual(first.parentPID, 1); XCTAssertEqual(first.uid, 501)
        XCTAssertEqual(first.cpuPercent, 12.5); XCTAssertEqual(first.residentBytes, 2_097_152)
        XCTAssertEqual(first.name, "Example App"); XCTAssertEqual(first.state, "S")
        XCTAssertEqual(try ProcessSnapshot.parse(Data("1 0 -2 0 0 S nobody".utf8)).entries[0].uid, UInt32.max - 1)
        for invalid in ["1 0 501 nan 2 S app", "1 0 501 0 -1 S app", "1 0 501 0 9223372036854775807 S app", "1 0 501 0 0 S", "1 0 501 0 0 S app\n1 0 501 0 0 S app"] { XCTAssertThrowsError(try ProcessSnapshot.parse(Data(invalid.utf8))) }
    }
    func testLiveSnapshotContainsCurrentTestProcess() throws {
        let snapshot = try ProcessSnapshot.read()
        let process = try XCTUnwrap(snapshot.entries.first { $0.pid == ProcessInfo.processInfo.processIdentifier })
        XCTAssertFalse(process.command.isEmpty); XCTAssertGreaterThan(process.residentBytes, 0)
    }
}
