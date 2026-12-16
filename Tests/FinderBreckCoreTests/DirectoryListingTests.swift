import XCTest
@testable import FinderBreckCore

final class DirectoryListingTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderBreckListing-\(UUID())")
        let real = root.appendingPathComponent("real")
        try FileManager.default.createDirectory(at: real.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try Data("a".utf8).write(to: real.appendingPathComponent("a.txt"))
        try Data("b".utf8).write(to: real.appendingPathComponent("sub/b.txt"))
        try Data().write(to: real.appendingPathComponent(".hidden"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: real)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    func testFolderLinkListsItsTargetUnderTheLinkPath() throws {
        let link = root.appendingPathComponent("link")
        // The failure this guards against: Foundation rejects the link itself.
        XCTAssertThrowsError(try FileManager.default.contentsOfDirectory(at: link, includingPropertiesForKeys: nil))
        let children = try DirectoryListing.children(of: link)
        XCTAssertEqual(Set(children.map(\.url.path)), [link.path + "/a.txt", link.path + "/sub"])
        XCTAssertTrue(children.allSatisfy { FileManager.default.fileExists(atPath: $0.url.path) })
        XCTAssertEqual(try FileBrowser.listDirectory(at: link).map(\.name), ["sub", "a.txt"])
    }
    func testFoldersBelowALinkKeepTheNavigatedPath() throws {
        let below = root.appendingPathComponent("link/sub")
        XCTAssertEqual(try DirectoryListing.children(of: below).map(\.url.path), [below.path + "/b.txt"])
    }
    func testChainsRelativeLinksAndSystemLinksResolve() throws {
        try FileManager.default.createSymbolicLink(atPath: root.path + "/chain", withDestinationPath: "link")
        XCTAssertEqual(try DirectoryListing.children(of: root.appendingPathComponent("chain")).count, 2)
        // /tmp is a link to /private/tmp, and Foundation's resolver strips that prefix back off.
        XCTAssertNoThrow(try DirectoryListing.children(of: URL(fileURLWithPath: "/tmp")))
    }
    func testOrdinaryFoldersAndHiddenFilesAreUnchanged() throws {
        let real = root.appendingPathComponent("real")
        XCTAssertEqual(Set(try DirectoryListing.children(of: real).map(\.url.lastPathComponent)), ["a.txt", "sub"])
        XCTAssertEqual(try DirectoryListing.children(of: root.appendingPathComponent("link"), includeHidden: true).count, 3)
        XCTAssertNil(DirectoryListing.linkTarget(of: real))
    }
    func testBrokenLinkNamesTheMissingOriginal() throws {
        let broken = root.appendingPathComponent("broken")
        try FileManager.default.createSymbolicLink(atPath: broken.path, withDestinationPath: "/nowhere/client-files")
        XCTAssertThrowsError(try DirectoryListing.children(of: broken)) {
            XCTAssertEqual($0 as? DirectoryListingError, .missingOriginal(name: "broken", target: "/nowhere/client-files"))
        }
        XCTAssertNil(DirectoryListing.linkTarget(of: broken))
    }
}
