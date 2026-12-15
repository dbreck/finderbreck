import XCTest
@testable import FinderBreckCore

final class DuplicateTests: XCTestCase {
    func testHashGroupsHiddenFilesAndSkipsLinksAndUniqueSizes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderBreckDuplicates-\(UUID())")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("nested"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["one", "nested/two", ".hidden"] { try Data("same".utf8).write(to: root.appendingPathComponent(name)) }
        try Data("else".utf8).write(to: root.appendingPathComponent("different"))
        try Data("unique size".utf8).write(to: root.appendingPathComponent("unique"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("loop"), withDestinationURL: root)
        let result = try DuplicateFiles.find(in: root)
        XCTAssertEqual(result.scannedFiles, 5); XCTAssertEqual(result.hashedFiles, 4)
        XCTAssertEqual(result.groups.count, 1); XCTAssertEqual(result.groups.first?.files.count, 3)
        XCTAssertEqual(result.groups.first?.size, 4); XCTAssertTrue(result.warnings.isEmpty)
        XCTAssertThrowsError(try DuplicateFiles.find(in: root, isCancelled: { true }))
        XCTAssertThrowsError(try DuplicateFiles.find(in: root.appendingPathComponent("loop")))
    }
    func testEmptyFilesAndHardLinksAreReportedPerPath() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderBreckDuplicates-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a")
        try Data().write(to: a)
        try FileManager.default.linkItem(at: a, to: root.appendingPathComponent("b"))
        let result = try DuplicateFiles.find(in: root)
        XCTAssertEqual(result.groups.count, 1); XCTAssertEqual(result.groups.first?.size, 0)
        XCTAssertEqual(result.groups.first?.files.count, 2)
    }
}
