import XCTest
import Darwin
@testable import FinderBreckCore

final class MetadataTests: XCTestCase {
    func testMetadataReportsModesIdentityAndLinkItself() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("data"), link = root.appendingPathComponent("link")
        try Data("metadata".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: file.path)
        let attribute = "com.clearph.finderbreck.test"
        let payload = Data([0, 1, 255, 2])
        let written = payload.withUnsafeBytes { bytes in file.path.withCString { path in
            attribute.withCString { setxattr(path, $0, bytes.baseAddress, bytes.count, 0, XATTR_NOFOLLOW) }
        } }
        XCTAssertEqual(written, 0)
        let info = try FileMetadata(url: file)
        XCTAssertEqual(info.extendedAttributes.first { $0.name == attribute }?.bytes, 4)
        XCTAssertTrue(info.detailWarnings.isEmpty)
        XCTAssertNil(info.accessControlList)
        let chmod = Process()
        chmod.executableURL = URL(fileURLWithPath: "/bin/chmod")
        chmod.arguments = ["+a", "user:" + NSUserName() + " allow read", file.path]
        try chmod.run(); chmod.waitUntilExit()
        XCTAssertEqual(chmod.terminationStatus, 0)
        let withACL = try FileMetadata(url: file)
        XCTAssertTrue(withACL.accessControlList?.contains(":allow:read") == true, withACL.accessControlList ?? "nil")
        XCTAssertTrue(withACL.detailWarnings.isEmpty)
        XCTAssertEqual(info.logicalBytes, 8); XCTAssertEqual(info.octalPermissions, "0640")
        XCTAssertEqual(info.permissionSummary, "rw-r-----"); XCTAssertEqual(info.ownerID, getuid())
        XCTAssertEqual(info.inode, try FileIdentity(url: file).inode); XCTAssertNil(info.linkTarget)
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "data")
        let linked = try FileMetadata(url: link)
        XCTAssertFalse(linked.extendedAttributes.contains { $0.name == attribute })
        XCTAssertEqual(linked.linkTarget, "data"); XCTAssertNotEqual(linked.inode, info.inode)
        XCTAssertEqual(linked.logicalBytes, 4)
        XCTAssertThrowsError(try FileMetadata(url: root.appendingPathComponent("missing")))
    }
}
