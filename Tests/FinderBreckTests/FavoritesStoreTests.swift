import AppKit
import SwiftUI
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

    func testAllCuratedSFSymbolsExistAndResolveLineAndFilledStyles() {
        XCTAssertGreaterThanOrEqual(SidebarIconCatalog.allSymbols.count, 140)
        var missing: [String] = []
        for item in SidebarIconCatalog.allSymbols {
            if !SidebarIconCatalog.symbolExists(item.baseName) {
                missing.append(item.baseName)
            }
            let outline = item.resolvedName(for: .outline)
            let filled = item.resolvedName(for: .filled)
            XCTAssertTrue(SidebarIconCatalog.symbolExists(outline), "Missing outline symbol: \(outline)")
            XCTAssertTrue(SidebarIconCatalog.symbolExists(filled), "Missing filled symbol: \(filled)")
        }
        XCTAssertEqual(missing, [], "Some curated SF Symbols do not exist on this macOS: \(missing)")

        let folder = SidebarIconCatalog.allSymbols.first { $0.baseName == "folder" }
        XCTAssertEqual(folder?.resolvedName(for: .outline), "folder")
        XCTAssertEqual(folder?.resolvedName(for: .filled), "folder.fill")

        let sparkles = SidebarIconCatalog.allSymbols.first { $0.baseName == "sparkles" }
        XCTAssertEqual(sparkles?.resolvedName(for: .outline), "sparkles")
        XCTAssertEqual(sparkles?.resolvedName(for: .filled), "sparkles")

        XCTAssertEqual(SidebarIconCatalog.inferredStyle(for: "folder.fill"), .filled)
        XCTAssertEqual(SidebarIconCatalog.inferredStyle(for: "folder"), .outline)
        XCTAssertEqual(SidebarIconCatalog.baseSymbolName(for: "paintbrush.fill"), "paintbrush")
    }

    func testSymbolAndEmojiCatalogSearchAndCategories() {
        let wpSymbols = SidebarIconCatalog.symbols(in: .all, matching: "wordpress")
        XCTAssertTrue(wpSymbols.contains { $0.baseName == "powerplug" })

        let codeSymbols = SidebarIconCatalog.symbols(in: .code, matching: "")
        XCTAssertFalse(codeSymbols.isEmpty)
        XCTAssertTrue(codeSymbols.allSatisfy { $0.category == .code })

        let emojis = SidebarIconCatalog.emojis(in: .all, matching: "")
        XCTAssertGreaterThanOrEqual(emojis.count, 130)
        XCTAssertEqual(Set(emojis.map(\.character)).count, emojis.count, "Emoji catalog should not contain duplicates")

        let rocketMatches = SidebarIconCatalog.emojis(in: .all, matching: "rocket")
        XCTAssertTrue(rocketMatches.contains { $0.character == "🚀" })
    }

    func testSingleEmojiExtractionHandlesPastingAndCompoundClusters() {
        XCTAssertEqual(SidebarIconCatalog.extractSingleEmoji(from: "🚀", previous: ""), "🚀")
        // Pasting after existing default emoji replaces it cleanly
        XCTAssertEqual(SidebarIconCatalog.extractSingleEmoji(from: "📁🚀", previous: "📁"), "🚀")
        // Pasting before existing default emoji replaces it cleanly
        XCTAssertEqual(SidebarIconCatalog.extractSingleEmoji(from: "🚀📁", previous: "📁"), "🚀")
        // Compound ZWJ and variation-selector emojis stay intact as a single character
        XCTAssertEqual(SidebarIconCatalog.extractSingleEmoji(from: "👨‍💻", previous: "📁"), "👨‍💻")
        XCTAssertEqual(SidebarIconCatalog.extractSingleEmoji(from: "📁🗂️", previous: "📁"), "🗂️")
        XCTAssertEqual(SidebarIconCatalog.extractSingleEmoji(from: "   ", previous: "📁"), "")
    }

    func testGroupUpdatePreservesChildrenWhileUpdatingIconAndColor() throws {
        let suite = NSTemporaryDirectory() + "FinderBreckGroupEdit-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = FavoritesStore(preferences: defaults)
        store.nodes = [
            .group("Personal", iconMode: .auto, tintHex: "#E63080", children: [
                .folder("DB", path: "/tmp/DB"),
                .folder("Resources", path: "/tmp/Resources")
            ])
        ]
        store.toggleCollapse(store.nodes[0].id)

        var edited = store.nodes[0]
        edited.name = "Personal Studio"
        edited.iconMode = .emoji("🚀")
        edited.tintHex = "#10B981"
        store.update(edited, targetGroupID: nil)

        XCTAssertEqual(store.nodes[0].name, "Personal Studio")
        XCTAssertEqual(store.nodes[0].iconMode, .emoji("🚀"))
        XCTAssertEqual(store.nodes[0].tintHex, "#10B981")
        XCTAssertTrue(store.nodes[0].isCollapsed)
        XCTAssertEqual(store.nodes[0].children.map(\.name), ["DB", "Resources"])
    }

    func testColorHexRoundTrip() {
        let color = Color(hex: "#E63080")
        XCTAssertNotNil(color)
        XCTAssertEqual(color?.hexString, "#E63080")
    }

    func testEditGroupSheetRendersAtFullWidthWithoutClipping() throws {
        _ = NSApplication.shared
        let suite = NSTemporaryDirectory() + "FinderBreckSheetRender-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = FavoritesStore(preferences: defaults)
        let cases: [(String, SidebarNode)] = [
            ("group-none", .group("Personal", iconMode: .auto, tintHex: "#E63080")),
            ("group-symbol-line", .group("Sites & Themes", iconMode: .symbol("paintbrush"), tintHex: "#F59E0B")),
            ("group-symbol-filled", .group("Clients", iconMode: .symbol("building.2.fill"), tintHex: "#3B82F6")),
            ("group-emoji", .group("Personal", iconMode: .emoji("🚀"), tintHex: "#E63080")),
            ("favorite-folder", .folder("Northstar · Theme", path: "/tmp", iconMode: .auto, badgeSymbol: "paintbrush.fill", tintHex: "#10B981"))
        ]

        let shotDir = ProcessInfo.processInfo.environment["FINDERBRECK_EDITOR_SHOT_DIR"]
        for (slug, node) in cases {
            let sheet = FavoriteEditorSheet(store: store, initial: node, initialGroupID: nil, isNew: false)
                .tint(AppTheme.shared.accentColor)
                .preferredColorScheme(.dark)
            let hosting = NSHostingView(rootView: sheet)
            let fitting = hosting.fittingSize
            XCTAssertEqual(fitting.width, 550, accuracy: 2, "\(slug) should fit cleanly inside the 550pt sheet without horizontal overflow")
            XCTAssertGreaterThan(fitting.height, 250, "\(slug) should have non-zero height")

            if let shotDir {
                try FileManager.default.createDirectory(atPath: shotDir, withIntermediateDirectories: true)
                let window = NSWindow(
                    contentRect: NSRect(x: -4000, y: -4000, width: fitting.width, height: fitting.height),
                    styleMask: [.titled],
                    backing: .buffered,
                    defer: false
                )
                window.appearance = NSAppearance(named: .darkAqua)
                window.isReleasedWhenClosed = false
                hosting.frame = NSRect(origin: .zero, size: fitting)
                window.contentView = hosting
                window.orderFrontRegardless()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))

                if let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
                    hosting.cacheDisplay(in: hosting.bounds, to: rep)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        try png.write(to: URL(fileURLWithPath: shotDir).appendingPathComponent("\(slug).png"))
                    }
                }
                window.close()
            }
        }
    }
}
