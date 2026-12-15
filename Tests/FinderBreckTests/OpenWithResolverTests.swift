import XCTest
@testable import FinderBreck

@MainActor final class OpenWithResolverTests: XCTestCase {
    func testRegisteredAppsAndRunningAppsResolveCleanly() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("fb-openwith-\(UUID()).txt")
        try Data("hello".utf8).write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let resolved = OpenWithResolver.registeredApps(for: [tmp])
        XCTAssertFalse(resolved.apps.isEmpty, "Expected at least one registered app for .txt")
        XCTAssertFalse(OpenWithResolver.installedApplications().isEmpty, "Expected installed apps in /Applications")
    }
}
