import Foundation
import XCTest
@testable import FinderBreck

final class UpdateCheckerTests: XCTestCase {
    func testSemanticVersionParsingAndComparison() {
        XCTAssertEqual(AppVersion("v0.1.2"), AppVersion(major: 0, minor: 1, patch: 2))
        XCTAssertEqual(AppVersion("0.1.2"), AppVersion(major: 0, minor: 1, patch: 2))
        XCTAssertTrue(AppVersion("v0.1.10")! > AppVersion("v0.1.2")!)
        XCTAssertTrue(AppVersion("v0.2.0")! > AppVersion("v0.1.9")!)
        XCTAssertTrue(AppVersion("v1.0.0")! > AppVersion("v0.9.9")!)
        XCTAssertFalse(AppVersion("v0.1.2")! > AppVersion("0.1.2")!)
        XCTAssertFalse(AppVersion("v0.1.1")! > AppVersion("0.1.2")!)
        XCTAssertEqual(AppVersion("v0.2.0-beta.1"), AppVersion(major: 0, minor: 2, patch: 0))
        XCTAssertNil(AppVersion("not-a-version"))
    }

    func testGitHubReleasePayloadSelectsPreferredAssets() throws {
        let json = """
        {
          "tag_name": "v0.1.2",
          "name": "FinderBreck v0.1.2",
          "body": "Auto update support",
          "html_url": "https://github.com/dbreck/finderbreck/releases/tag/v0.1.2",
          "draft": false,
          "prerelease": false,
          "assets": [
            {
              "name": "FinderBreck-0.1.2.dmg",
              "browser_download_url": "https://github.com/dbreck/finderbreck/releases/download/v0.1.2/FinderBreck-0.1.2.dmg",
              "size": 11000000
            },
            {
              "name": "FinderBreck.dmg",
              "browser_download_url": "https://github.com/dbreck/finderbreck/releases/download/v0.1.2/FinderBreck.dmg",
              "size": 11000000
            },
            {
              "name": "FinderBreck-0.1.2.zip",
              "browser_download_url": "https://github.com/dbreck/finderbreck/releases/download/v0.1.2/FinderBreck-0.1.2.zip",
              "size": 9500000
            },
            {
              "name": "FinderBreck.zip",
              "browser_download_url": "https://github.com/dbreck/finderbreck/releases/download/v0.1.2/FinderBreck.zip",
              "size": 9500000
            }
          ]
        }
        """
        let payload = try JSONDecoder().decode(GitHubReleasePayload.self, from: Data(json.utf8))
        XCTAssertEqual(payload.preferredZipAsset?.name, "FinderBreck.zip")
        XCTAssertEqual(payload.preferredDMGAsset?.name, "FinderBreck.dmg")
        XCTAssertEqual(AppVersion(payload.tagName), AppVersion(major: 0, minor: 1, patch: 2))
    }
}
