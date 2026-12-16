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
        let gracewater = SidebarNode.folder("Gracewater · Theme", path: "/tmp/Gracewater", badgeSymbol: "paintbrush.fill")
        let miramar = SidebarNode.folder("Mira Mar · Theme", path: "/tmp/MiraMar", badgeSymbol: "paintbrush.fill")

        store.addFolder(clientsFolder, toGroup: clientsGroupID)
        store.addFolder(gracewater, toGroup: clientsGroupID)
        store.addFolder(miramar, toGroup: clientsGroupID)

        // Manual reorder inside group
        store.moveChild(miramar.id, inGroup: clientsGroupID, by: -1)
        store.toggleCollapse(clientsGroupID)

        let reloaded = FavoritesStore(preferences: defaults)
        XCTAssertEqual(reloaded.nodes.count, 1)
        XCTAssertTrue(reloaded.nodes[0].isGroup)
        XCTAssertNil(reloaded.nodes[0].path)
        XCTAssertTrue(reloaded.nodes[0].isCollapsed)
        XCTAssertEqual(reloaded.nodes[0].children.map(\.name), ["Clients", "Mira Mar · Theme", "Gracewater · Theme"])
    }

    func testSmartWordPressThemeSuggestion() {
        let url = URL(fileURLWithPath: "/Users/danny/Sites/gracewater/app/public/wp-content/themes/salient-child")
        let suggested = FavoritesStore.suggestedNode(for: url)
        XCTAssertEqual(suggested.name, "Gracewater · Theme")
        XCTAssertEqual(suggested.badgeSymbol, "paintbrush.fill")
        XCTAssertEqual(suggested.path, url.path)
    }
}
