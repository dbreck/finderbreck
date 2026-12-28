import XCTest
@testable import FinderBreckCore

final class ServerAddressTests: XCTestCase {
    private func url(_ text: String) throws -> String { try ServerAddress(text).url.absoluteString }

    func testWaysPeopleTypeAServer() throws {
        XCTAssertEqual(try url("smb://danlinux"), "smb://danlinux")
        XCTAssertEqual(try url("  danlinux \n"), "smb://danlinux")
        XCTAssertEqual(try url("danlinux/public/"), "smb://danlinux/public")
        XCTAssertEqual(try url("SMB://192.168.1.20/Public"), "smb://192.168.1.20/Public")
        XCTAssertEqual(try url("cifs://nas/media"), "smb://nas/media")
        XCTAssertEqual(try url(#"\\OFFICE\Shared Files\2026"#), "smb://OFFICE/Shared%20Files/2026")
        XCTAssertEqual(try url("nfs://nas/export/home"), "nfs://nas/export/home")
        XCTAssertEqual(try url("smb://nas:4450/media"), "smb://nas:4450/media")
    }
    func testNamesAlreadyEscapedAreNotEscapedTwice() throws {
        XCTAssertEqual(try url("smb://nas/My%20Files"), "smb://nas/My%20Files")
        XCTAssertEqual(try url("smb://nas/My Files"), "smb://nas/My%20Files")
        XCTAssertEqual(try ServerAddress("smb://nas/100% done").share, "100% done")
    }
    func testPasswordIsUsedButNeverKeptOrShown() throws {
        let address = try ServerAddress("smb://dan:secret@danlinux/My Files")
        XCTAssertEqual(address.url.password, "secret")
        XCTAssertEqual(address.saved, "smb://dan@danlinux/My%20Files")
        XCTAssertEqual(address.display, "smb://dan@danlinux/My Files")
        XCTAssertEqual(try ServerAddress(address.saved).url.absoluteString, address.saved)
    }
    func testGuestsAreNotAskedForAPassword() throws {
        for text in ["smb://guest@danlinux/public", "smb://guest:@danlinux/public"] {
            let address = try ServerAddress(text)
            XCTAssertEqual(address.url.absoluteString, "smb://guest:@danlinux/public")
            XCTAssertEqual(address.saved, "smb://guest:@danlinux/public")
            XCTAssertEqual(address.display, "smb://guest@danlinux/public")
        }
    }
    func testOtherAddressesAreRefused() {
        XCTAssertThrowsError(try ServerAddress("  ")) { XCTAssertEqual($0 as? ServerAddress.Problem, .empty) }
        XCTAssertThrowsError(try ServerAddress("sftp://danlinux")) { XCTAssertEqual($0 as? ServerAddress.Problem, .unsupported("sftp")) }
        XCTAssertThrowsError(try ServerAddress("smb://"))
        XCTAssertThrowsError(try ServerAddress("/Users/dan"))
    }
    func testPathFieldsOnlyTreatClearAddressesAsServers() {
        for text in ["smb://danlinux", "SMB://x", #"\\office\files"#, "nfs://nas/a", "cifs://a/b"] { XCTAssertTrue(ServerAddress.isServer(text), text) }
        for text in ["danlinux", "~/smb", "/Volumes/public", "file:///tmp", "https://example.com", #"My\ Folder"#] { XCTAssertFalse(ServerAddress.isServer(text), text) }
    }
    func testBareNamesFallBackToLocal() throws {
        XCTAssertEqual(try ServerAddress("smb://dan@danlinux/public").localAlternative?.url.absoluteString, "smb://dan@danlinux.local/public")
        XCTAssertNil(try ServerAddress("smb://danlinux.local").localAlternative)
        XCTAssertNil(try ServerAddress("smb://10.0.0.4").localAlternative)
    }
    func testNearbyServersReadAsTheirNames() throws {
        let address = try ServerAddress(service: "Dan’s Mac mini")
        XCTAssertEqual(address.serverName, "Dan’s Mac mini")
        XCTAssertEqual(address.display, "smb://Dan’s Mac mini")
        XCTAssertEqual(try ServerAddress(address.saved), address)
        XCTAssertEqual(address.localAlternative?.host, "Dans-Mac-mini.local")
    }
}
