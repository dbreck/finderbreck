import XCTest
@testable import FinderBreckCore

final class HexFileEditorTests: XCTestCase {
    func testEveryByteFormattingAndStrictParsing() throws {
        let all = Data((0...255).map(UInt8.init))
        XCTAssertEqual(try HexFileEditor.parse(HexFileEditor.format(all)), all)
        XCTAssertEqual(try HexFileEditor.parse("00 ff\n41\t0a"), Data([0, 255, 65, 10]))
        XCTAssertEqual(try HexFileEditor.parse(" \n"), Data())
        for invalid in ["0", "000", "0xFF", "GG", "-1", "ＦＦ", String(repeating: "FF ", count: HexFileEditor.byteLimit + 1)] { XCTAssertThrowsError(try HexFileEditor.parse(invalid)) }
    }
    func testBinaryEditRoundTripUndoAndStaleRefusal() throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("FinderBreckHex-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var backups: [URL] = []
        defer { try? fm.removeItem(at: root); for url in backups { try? fm.removeItem(at: url) } }
        let file = root.appendingPathComponent("bytes.bin"), original = Data([0, 255, 128, 42])
        try original.write(to: file)
        let snapshot = try HexFileEditor.load(file)
        let plan = try HexFileEditor.preview(snapshot: snapshot, text: "00 01 FE FF 80")
        let restored = try JSONDecoder().decode(OperationPlan.self, from: JSONEncoder().encode(plan))
        let undo = try restored.execute(); backups += undo.compactMap(\.source)
        XCTAssertEqual(try Data(contentsOf: file), Data([0, 1, 254, 255, 128]))
        let redo = try OperationPlan(operations: undo).execute(); backups += redo.compactMap(\.source)
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertThrowsError(try plan.execute())
        let fresh = try HexFileEditor.load(file)
        try Data([99]).write(to: file)
        XCTAssertThrowsError(try HexFileEditor.preview(snapshot: fresh, text: "01"))
        XCTAssertEqual(try Data(contentsOf: file), Data([99]))
        try Data(repeating: 0, count: HexFileEditor.byteLimit + 1).write(to: file)
        XCTAssertThrowsError(try HexFileEditor.load(file))
    }
}
