import XCTest
@testable import FinderBreckCore

final class SearchTests: XCTestCase {
    var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("FinderBreckSearch-\(UUID())")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("nested"), withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    func file(_ name: String, _ data: Data) throws -> URL { let url = root.appendingPathComponent(name); try data.write(to: url); return url }
    func testNameRegexSizeDateAndHiddenScope() throws {
        let matching = try file("nested/Report-12.txt", Data("match".utf8))
        _ = try file(".Report-99.txt", Data("hidden".utf8))
        _ = try file("other.txt", Data("no".utf8))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: matching.path)
        var query = FileSearchQuery(root: root); query.name = "^report-[0-9]+\\.txt$"; query.regex = true
        query.minimumSize = 4; query.maximumSize = 10
        query.modifiedAfter = Date(timeIntervalSince1970: 90); query.modifiedBefore = Date(timeIntervalSince1970: 110)
        XCTAssertEqual(try FileSearch.run(query).items.map { try FileIdentity(url: $0.url) }, [try FileIdentity(url: matching)])
        query.recursive = false; XCTAssertTrue(try FileSearch.run(query).items.isEmpty)
        query = FileSearchQuery(root: root); query.name = "Report"; query.includeHidden = true
        XCTAssertEqual(try FileSearch.run(query).items.count, 2)
    }
    func testContentChunkBoundaryAndNoSymlinkTraversal() throws {
        var data = Data(repeating: 65, count: 65534); data.append(Data("needle".utf8)); data.append(Data(repeating: 66, count: 100))
        let match = try file("nested/match.txt", data)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("file-link"), withDestinationURL: match)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("folder-link"), withDestinationURL: root.appendingPathComponent("nested"))
        var query = FileSearchQuery(root: root); query.content = "needle"
        XCTAssertEqual(try FileSearch.run(query).items.map { try FileIdentity(url: $0.url) }, [try FileIdentity(url: match)])
        query.contentByteLimit = 100
        let result = try FileSearch.run(query)
        XCTAssertTrue(result.items.isEmpty); XCTAssertEqual(result.oversizedContentFiles, 1)
    }
    func testCancellationInvalidQueryAndResultLimit() throws {
        _ = try file("one", Data()); _ = try file("two", Data())
        var query = FileSearchQuery(root: root)
        XCTAssertThrowsError(try FileSearch.run(query, isCancelled: { true })) { XCTAssertTrue($0 is CancellationError) }
        query.name = "["; query.regex = true; XCTAssertThrowsError(try FileSearch.run(query))
        query.name = ""; query.regex = false; query.minimumSize = 10; query.maximumSize = 1
        XCTAssertThrowsError(try FileSearch.run(query))
        query.minimumSize = nil; query.maximumSize = nil; query.resultLimit = 1
        let result = try FileSearch.run(query)
        XCTAssertEqual(result.items.count, 1); XCTAssertTrue(result.limited)
    }
}
