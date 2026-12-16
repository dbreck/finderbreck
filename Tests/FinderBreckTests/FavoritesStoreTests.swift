import XCTest
@testable import FinderBreck

@MainActor final class FavoritesStoreTests: XCTestCase {
    func testCollapsibleManualGroupsPreserveOrderAndPersistence() throws {
        let suite = NSTemporaryDirectory() + "FinderBreckFavorites-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = FavoritesStore(preferences: defaults)
        store.nodes = []
        let clientsGroupID = store.addGroup(named: "Clients", tintHex: "#38BDF8")
        let clientsFolder = SidebarNode.folder("Clients", path: "/tmp/Clients")
        let northstar = SidebarNode.folder("Northstar · Theme", path: "/tmp/Northstar", badgeSymbol: "paintbrush.fill")
        let solstice = SidebarNode.folder("Solstice · Theme", path: "/tmp/Solstice", badgeSymbol: "paintbrush.fill")

        store.addFolder(clientsFolder, toGroup: clientsGroupID)
        store.addFolder(northstar, toGroup: clientsGroupID)
        store.addFolder(solstice, toGroup: clientsGroupID)

        // Manual reorder inside group
        store.moveChild(solstice.id, inGroup: clientsGroupID, by: -1)
        store.toggleCollapse(clientsGroupID)

        let reloaded = FavoritesStore(preferences: defaults)
        XCTAssertEqual(reloaded.nodes.count, 1)
        XCTAssertTrue(reloaded.nodes[0].isGroup)
        XCTAssertNil(reloaded.nodes[0].path)
        XCTAssertTrue(reloaded.nodes[0].isCollapsed)
        XCTAssertEqual(reloaded.nodes[0].children.map(\.name), ["Clients", "Solstice · Theme", "Northstar · Theme"])
    }

    func testSmartWordPressThemeSuggestion() {
        let url = URL(fileURLWithPath: "/Users/danny/Sites/northstar/app/public/wp-content/themes/salient-child")
        let suggested = FavoritesStore.suggestedNode(for: url)
        XCTAssertEqual(suggested.name, "Northstar · Theme")
        XCTAssertEqual(suggested.badgeSymbol, "paintbrush.fill")
        XCTAssertEqual(suggested.path, url.path)
    }
}
