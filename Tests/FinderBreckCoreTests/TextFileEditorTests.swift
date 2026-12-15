import XCTest
import Darwin
@testable import FinderBreckCore

final class TextFileEditorTests: XCTestCase {
    func testUTF8BOMSaveUndoRedoPreservesMetadata() throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("FinderBreckText-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var backups: [URL] = []
        defer { try? fm.removeItem(at: root); for url in backups { try? fm.removeItem(at: url) } }
        let file = root.appendingPathComponent("text.txt")
        let original = Data([0xef, 0xbb, 0xbf]) + Data("original\r\n".utf8)
        try original.write(to: file); try fm.setAttributes([.posixPermissions: 0o640], ofItemAtPath: file.path)
        let attr = Data("metadata".utf8)
        XCTAssertEqual(attr.withUnsafeBytes { ptr in file.path.withCString { setxattr($0, "com.clearph.finderbreck.test", ptr.baseAddress, attr.count, 0, 0) } }, 0)
        let snapshot = try TextFileEditor.load(file)
        XCTAssertEqual(snapshot.text, "original\r\n"); XCTAssertTrue(snapshot.hasBOM)
        let plan = try TextFileEditor.preview(snapshot: snapshot, text: "changed café\r\n")
        let restored = try JSONDecoder().decode(OperationPlan.self, from: JSONEncoder().encode(plan))
        let undo = try restored.execute(); backups += undo.compactMap(\.source)
        let edited = Data([0xef, 0xbb, 0xbf]) + Data("changed café\r\n".utf8)
        XCTAssertEqual(try Data(contentsOf: file), edited)
        XCTAssertEqual(try FileStamp(url: file).mode & 0o777, 0o640)
        XCTAssertEqual(file.path.withCString { getxattr($0, "com.clearph.finderbreck.test", nil, 0, 0, 0) }, attr.count)
        let redo = try OperationPlan(operations: undo).execute(); backups += redo.compactMap(\.source)
        XCTAssertEqual(try Data(contentsOf: file), original)
        let undoAgain = try OperationPlan(operations: redo).execute(); backups += undoAgain.compactMap(\.source)
        XCTAssertEqual(try Data(contentsOf: file), edited)
        XCTAssertFalse(try fm.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix(".FinderBreck-") })
    }
    func testChangedFileRefusesSaveAndUndo() throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("FinderBreckText-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("text")
        try Data("before".utf8).write(to: file)
        let snapshot = try TextFileEditor.load(file)
        let plan = try TextFileEditor.preview(snapshot: snapshot, text: "edited")
        try Data("external".utf8).write(to: file)
        XCTAssertThrowsError(try plan.execute())
        XCTAssertThrowsError(try TextFileEditor.preview(snapshot: snapshot, text: "edited"))
        XCTAssertEqual(try String(contentsOf: file), "external")
        let undo = try TextFileEditor.preview(snapshot: TextFileEditor.load(file), text: "saved").execute()
        defer { for operation in undo { if let url = operation.source { try? fm.removeItem(at: url) } } }
        try Data("later edit".utf8).write(to: file)
        XCTAssertThrowsError(try OperationPlan(operations: undo).execute())
        XCTAssertEqual(try String(contentsOf: file), "later edit")
    }
    func testRefusesBinaryLargeSymlinkAndHardLink() throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("FinderBreckText-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("text"), link = root.appendingPathComponent("link")
        for data in [Data([0xff]), Data([0]), Data(repeating: 65, count: TextFileEditor.byteLimit + 1)] {
            try data.write(to: file); XCTAssertThrowsError(try TextFileEditor.load(file))
        }
        try Data("plain".utf8).write(to: file)
        try fm.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertThrowsError(try TextFileEditor.load(link))
        try fm.removeItem(at: link); try fm.linkItem(at: file, to: link)
        XCTAssertThrowsError(try TextFileEditor.load(file))
    }
}
