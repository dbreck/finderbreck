import XCTest
@testable import FinderBreckCore

final class TagTests: XCTestCase {
    var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderBreckTags-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    func testTagsRoundTripUndoRedoAndCodable() throws {
        let file = root.appendingPathComponent("file")
        try Data("unchanged".utf8).write(to: file)
        let plan = try FileTags.preview(urls: [file], names: [" Work ", "Review", "Work"], mode: .add)
        let restored = try JSONDecoder().decode(OperationPlan.self, from: JSONEncoder().encode(plan))
        let undo = try restored.execute()
        XCTAssertEqual(try FileTags.read(file), ["Review", "Work"])
        let redo = try OperationPlan(operations: undo).execute()
        XCTAssertEqual(try FileTags.read(file), [])
        try OperationPlan(operations: redo).execute()
        XCTAssertEqual(try FileTags.read(file), ["Review", "Work"])
        XCTAssertEqual(try String(contentsOf: file), "unchanged")
    }
    func testChangedTagsBlockUndoAndStalePlan() throws {
        let undo = try FileTags.preview(urls: [root], names: ["First"], mode: .add).execute()
        let stale = try FileTags.preview(urls: [root], names: ["Second"], mode: .add)
        try FileTags.preview(urls: [root], names: ["External"], mode: .replace).execute()
        XCTAssertThrowsError(try OperationPlan(operations: undo).execute())
        XCTAssertThrowsError(try stale.execute())
        XCTAssertEqual(try FileTags.read(root), ["External"])
    }
    func testRemoveNoOpAndLinkRefusal() throws {
        try FileTags.preview(urls: [root], names: ["Keep", "Remove"], mode: .add).execute()
        try FileTags.preview(urls: [root], names: ["Remove"], mode: .remove).execute()
        XCTAssertEqual(try FileTags.read(root), ["Keep"])
        XCTAssertTrue(try FileTags.preview(urls: [root], names: ["Keep"], mode: .add).operations.isEmpty)
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
        XCTAssertThrowsError(try FileTags.preview(urls: [link], names: ["Tag"], mode: .add))
        XCTAssertThrowsError(try FileTags.normalized(["a\nb"]))
    }

    func testColorPreservationAndExternalRecolorRefusesUndo() throws {
        let key = "com.apple.metadata:_kMDItemUserTags"
        func set(_ tags: [String]) throws {
            let bytes = try PropertyListSerialization.data(fromPropertyList: tags, format: .binary, options: 0)
            XCTAssertEqual(bytes.withUnsafeBytes { setxattr(root.path, key, $0.baseAddress, bytes.count, 0, 0) }, 0)
        }
        try set(["Alpha\n6", "Beta\n2"])
        let undo = try FileTags.preview(urls: [root], names: ["Gamma"], mode: .add).execute()
        func raw() throws -> [String] {
            var bytes = Data(count: 2048)
            let count = bytes.withUnsafeMutableBytes { getxattr(root.path, key, $0.baseAddress, 2048, 0, 0) }
            guard count > 0 else { throw CocoaError(.fileReadUnknown) }
            return try XCTUnwrap(PropertyListSerialization.propertyList(from: bytes.prefix(count), format:nil) as? [String])
        }
        let saved = try raw()
        XCTAssertTrue(saved.contains("Alpha\n6") && saved.contains("Beta\n2"))
        try set(["Alpha\n4", "Beta\n2", "Gamma\n0"])
        XCTAssertThrowsError(try OperationPlan(operations: undo).execute())
        XCTAssertTrue(try raw().contains("Alpha\n4"))
    }
}
