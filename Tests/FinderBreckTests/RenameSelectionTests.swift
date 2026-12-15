import Foundation
import XCTest
@testable import FinderBreck

final class RenameSelectionTests: XCTestCase {
    func testStandardFileExtensionSelectsStemOnly() {
        let range = RenameSelection.range(for: "hero-banner.png", isDirectory: false)
        XCTAssertEqual(range, NSRange(location: 0, length: 11))
    }

    func testMultiDotFilenameSelectsBeforeLastDot() {
        let range = RenameSelection.range(for: "archive.tar.gz", isDirectory: false)
        XCTAssertEqual(range, NSRange(location: 0, length: 11))
    }

    func testDotfileWithoutSecondaryExtensionSelectsFullName() {
        let range = RenameSelection.range(for: ".gitignore", isDirectory: false)
        XCTAssertEqual(range, NSRange(location: 0, length: 10))
    }

    func testDotfileWithSecondaryExtensionSelectsBeforeLastDot() {
        let range = RenameSelection.range(for: ".env.local", isDirectory: false)
        XCTAssertEqual(range, NSRange(location: 0, length: 4))
    }

    func testDirectoryWithDotSelectsFullName() {
        let range = RenameSelection.range(for: "release.v1.2", isDirectory: true)
        XCTAssertEqual(range, NSRange(location: 0, length: 12))
    }

    func testExtensionlessFileSelectsFullName() {
        let range = RenameSelection.range(for: "Makefile", isDirectory: false)
        XCTAssertEqual(range, NSRange(location: 0, length: 8))
    }

    func testTrailingDotSelectsFullName() {
        let range = RenameSelection.range(for: "draft.", isDirectory: false)
        XCTAssertEqual(range, NSRange(location: 0, length: 6))
    }
}
