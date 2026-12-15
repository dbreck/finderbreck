import XCTest
@testable import FinderBreckCore

final class ExtractionTests: XCTestCase {
    private let fixtures: [String: String] = [
        "corrupt": "UEsDBBQAAAAAACllUl0VaixCBwAAAAcAAAAEAAAAZGF0YXBheWxvYWVQSwECFAMUAAAAAAApZVJdFWosQgcAAAAHAAAABAAAAAAAAAAAAAAAgAEAAAAAZGF0YVBLBQYAAAAAAQABADIAAAApAAAAAAA=",
        "truncated": "UEsDBBQAAAAAACllUl0VaixCBwAAAAcAAAAEAAAAZGF0",
        "normal": "UEsDBBQAAAAAAAAAIQAVaixCBwAAAAcAAAAPAAAAbmVzdGVkL2ZpbGUudHh0cGF5bG9hZFBLAwQUAAAAAAAAACEAR93ceQIAAAACAAAABwAAAC5oaWRkZW5va1BLAQIUAxQAAAAAAAAAIQAVaixCBwAAAAcAAAAPAAAAAAAAAAAAAACkgQAAAABuZXN0ZWQvZmlsZS50eHRQSwECFAMUAAAAAAAAACEAR93ceQIAAAACAAAABwAAAAAAAAAAAAAApIE0AAAALmhpZGRlblBLBQYAAAAAAgACAHIAAABbAAAAAAA=",
        "traversal": "UEsDBBQAAAAAAAAAIQD7OSuCAwAAAAMAAAAJAAAALi4vZXNjYXBlYmFkUEsBAhQDFAAAAAAAAAAhAPs5K4IDAAAAAwAAAAkAAAAAAAAAAAAAAKSBAAAAAC4uL2VzY2FwZVBLBQYAAAAAAQABADcAAAAqAAAAAAA=",
        "absolute": "UEsDBBQAAAAAAAAAIQD7OSuCAwAAAAMAAAALAAAAL3RtcC9lc2NhcGViYWRQSwECFAMUAAAAAAAAACEA+zkrggMAAAADAAAACwAAAAAAAAAAAAAApIEAAAAAL3RtcC9lc2NhcGVQSwUGAAAAAAEAAQA5AAAALAAAAAAA",
        "duplicate": "UEsDBBQAAAAAAAAAIQDxhmx6AwAAAAMAAAABAAAAYW9uZVBLAwQUAAAAAAAAACEAZorKEQMAAAADAAAAAQAAAGF0d29QSwECFAMUAAAAAAAAACEA8YZsegMAAAADAAAAAQAAAAAAAAAAAAAApIEAAAAAYVBLAQIUAxQAAAAAAAAAIQBmisoRAwAAAAMAAAABAAAAAAAAAAAAAACkgSIAAABhUEsFBgAAAAACAAIAXgAAAEQAAAAAAA==",
        "symlink": "UEsDBBQAAAAAAAAAIQCjZRntCQAAAAkAAAAEAAAAbGluay4uL2VzY2FwZVBLAQIUAxQAAAAAAAAAIQCjZRntCQAAAAkAAAAEAAAAAAAAAAAAAAD/oQAAAABsaW5rUEsFBgAAAAABAAEAMgAAACsAAAAAAA=="
    ]
    private func fixture(_ name: String, root: URL) throws -> URL {
        let url = root.appendingPathComponent(name + ".zip")
        try XCTUnwrap(Data(base64Encoded: fixtures[name]!)).write(to: url)
        return url
    }
    func testExtractionRoundTripAndGuardedUndo() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try fixture("normal", root: root)
        let plan = try ZipArchive.previewExtraction(sources: [source], destination: root)
        let decoded = try JSONDecoder().decode(OperationPlan.self, from: JSONEncoder().encode(plan))
        let undo = try decoded.execute()
        let output = root.appendingPathComponent("normal extracted")
        XCTAssertEqual(try String(contentsOf: output.appendingPathComponent("nested/file.txt")), "payload")
        XCTAssertEqual(try String(contentsOf: output.appendingPathComponent(".hidden")), "ok")
        XCTAssertThrowsError(try ZipArchive.previewExtraction(sources: [source], destination: root))
        let redo = try OperationPlan(operations: undo).execute()
        defer { for operation in redo { if let url = operation.source { try? FileManager.default.removeItem(at: url) } } }
        XCTAssertFalse(FileSafety.exists(output)); XCTAssertTrue(FileSafety.exists(source))
    }
    func testUnsafeArchivesAndLimitsLeaveNoOutput() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["traversal", "absolute", "duplicate", "symlink", "corrupt", "truncated", "normal"] {
            let source = try fixture(name, root: root), output = root.appendingPathComponent(name + " output")
            XCTAssertThrowsError(try ZipArchive.extract(source: source, destination: output, expected: FileStamp(url: source), byteLimit: name == "normal" ? 2 : 1000))
            XCTAssertFalse(FileSafety.exists(output))
        }
        let source = root.appendingPathComponent("normal.zip"), output = root.appendingPathComponent("limited")
        XCTAssertThrowsError(try ZipArchive.extract(source: source, destination: output, expected: FileStamp(url: source), entryLimit: 1))
        XCTAssertFalse(FileSafety.exists(output))
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix(".FinderBreck-extract-") })
    }
}
