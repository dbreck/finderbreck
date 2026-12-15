import XCTest
@testable import FinderBreck

@MainActor final class ListSortTests: XCTestCase {
    func testKindSectionsKeepEachFileExactlyOnceAndPreserveWithinGroupOrder() {
        let root = URL(fileURLWithPath: "/tmp")
        func item(_ name: String, _ kind: String, directory: Bool = false) -> BrowserItem {
            BrowserItem(url: root.appendingPathComponent(name), directory: directory, link: false, size: 0, modified: .distantPast, kind: kind)
        }
        let items = [item("z.txt", "Text"), item("image", "Image"), item("folder", "Folder", directory: true), item("a.txt", "Text")]
        let rows = BrowserListRow.make(items, grouped: true, foldersFirst: true)
        XCTAssertEqual(rows.compactMap(\.heading), ["Folder · 1", "Image · 1", "Text · 2"])
        XCTAssertEqual(rows.compactMap { $0.item?.name }, ["folder", "image", "z.txt", "a.txt"])
        XCTAssertEqual(Set(rows.compactMap { $0.item?.url }), Set(items.map(\.url)))
        XCTAssertTrue(rows.filter { $0.heading != nil }.allSatisfy { $0.item == nil })
        XCTAssertEqual(BrowserListRow.make(items, grouped: false, foldersFirst: true).compactMap { $0.item?.name }, items.map(\.name))
        XCTAssertTrue(BrowserListRow.make([], grouped: true, foldersFirst: true).isEmpty)
    }
    func testSortTiesAreDeterministicAndSelectionSurvivesReordering() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let tab = BrowserTab(root)
        for _ in 0..<200 { if !tab.loading { break }; try await Task.sleep(for: .milliseconds(10)) }
        let names = ["file2", "File2", "file10", "file1"]
        let rows = names.map { BrowserItem(url: root.appendingPathComponent($0), directory: false, link: false, size: 5, modified: Date(timeIntervalSince1970: 100), kind: "Text") }
        tab.items = rows; tab.selection = [rows[0].url, rows[2].url]
        for sort in BrowserSort.allCases {
            tab.sort = sort; tab.ascending = true
            let forward = tab.visible.map(\.url)
            tab.items = rows.reversed()
            XCTAssertEqual(tab.visible.map(\.url), forward)
            tab.ascending = false
            XCTAssertEqual(tab.visible.map(\.url), Array(forward.reversed()))
            XCTAssertEqual(Set(tab.selected.map(\.url)), [rows[0].url, rows[2].url])
        }
    }
}
