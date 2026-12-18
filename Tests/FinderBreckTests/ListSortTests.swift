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
        XCTAssertTrue(rows.filter { $0.group != nil }.allSatisfy { $0.item == nil })
        XCTAssertEqual(BrowserListRow.make(items, grouped: false, foldersFirst: true).compactMap { $0.item?.name }, items.map(\.name))
        XCTAssertTrue(BrowserListRow.make([], grouped: true, foldersFirst: true).isEmpty)
    }

    func testKindPluralizationAndSymbols() {
        let root = URL(fileURLWithPath: "/tmp")
        func item(_ name: String, _ kind: String, directory: Bool = false) -> BrowserItem {
            BrowserItem(url: root.appendingPathComponent(name), directory: directory, link: false, size: 0, modified: .distantPast, kind: kind)
        }
        let items = [
            item("a", "Folder", directory: true),
            item("b", "Folder", directory: true),
            item("one.png", "PNG image"),
            item("two.png", "PNG image"),
            item("doc.pdf", "PDF Document"),
            item("doc2.pdf", "PDF Document"),
            item("link1", "Alias"),
            item("link2", "Alias"),
            item("main.swift", "Swift Source"),
            item("util.swift", "Swift Source"),
            item("solo.zip", "ZIP archive")
        ]
        let rows = BrowserListRow.make(items, grouped: true, foldersFirst: true)
        let groups = rows.compactMap(\.group)
        XCTAssertEqual(groups.map(\.title), ["Folders", "Aliases", "PDF Documents", "PNG images", "Swift Source", "ZIP archive"])
        XCTAssertEqual(groups.map(\.count), [2, 2, 2, 2, 2, 1])
        XCTAssertEqual(groups.first?.symbol, "folder.fill")
        XCTAssertEqual(BrowserListRow.symbol(for: "Disk Image", isFolder: false), "opticaldiscdrive.fill")
        XCTAssertEqual(BrowserListRow.symbol(for: "PNG image", isFolder: false), "photo.fill")
        XCTAssertEqual(BrowserListRow.pluralized("Folder", count: 1), "Folder")
        XCTAssertEqual(BrowserListRow.pluralized("Folder", count: 37), "Folders")
        XCTAssertEqual(BrowserListRow.pluralized("HTML text", count: 4), "HTML text")
    }

    func testExpandedFoldersInsertIndentedChildrenAndSelectionResolvesNestedItems() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fb-expand-\(UUID().uuidString)", isDirectory: true)
        let sub = root.appendingPathComponent("Stair Tiles", isDirectory: true)
        let nested = sub.appendingPathComponent("Archive", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let topFile = root.appendingPathComponent("readme.txt")
        let childA = sub.appendingPathComponent("stairs-01.jpg")
        let childB = sub.appendingPathComponent("stairs-02.jpg")
        let deepFile = nested.appendingPathComponent("old.txt")
        try Data("hi".utf8).write(to: topFile)
        try Data("a".utf8).write(to: childA)
        try Data("b".utf8).write(to: childB)
        try Data("old".utf8).write(to: deepFile)

        let tab = BrowserTab(root)
        for _ in 0..<200 { if !tab.loading && !tab.visible.isEmpty { break }; try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(tab.visible.map(\.name), ["Stair Tiles", "readme.txt"])

        // Expand top-level folder
        tab.expand(sub)
        for _ in 0..<200 { if !tab.loadingExpanded.contains(sub) && tab.expandedChildren[sub] != nil { break }; try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(tab.expandedFolders.contains(sub))
        XCTAssertEqual(tab.expandedChildren[sub]?.map(\.name), ["Archive", "stairs-01.jpg", "stairs-02.jpg"])

        // Expand nested folder
        tab.expand(nested)
        for _ in 0..<200 { if !tab.loadingExpanded.contains(nested) && tab.expandedChildren[nested] != nil { break }; try await Task.sleep(for: .milliseconds(10)) }

        let rows = BrowserListRow.make(
            tab.visible,
            grouped: false,
            foldersFirst: tab.foldersFirst,
            expanded: tab.expandedFolders,
            children: tab.expandedChildren,
            loading: tab.loadingExpanded
        )
        XCTAssertEqual(rows.compactMap { $0.item?.name }, ["Stair Tiles", "Archive", "old.txt", "stairs-01.jpg", "stairs-02.jpg", "readme.txt"])
        XCTAssertEqual(rows.map(\.depth), [0, 1, 2, 1, 1, 0])
        XCTAssertEqual(rows.map(\.isExpanded), [true, true, false, false, false, false])

        // Selecting a nested file resolves in `tab.selected` so Inspector, Quick Look, and file actions see it.
        tab.selection = [deepFile]
        XCTAssertEqual(tab.selected.map(\.url), [deepFile])

        // Collapsing parent prunes hidden nested selection and collapses rows.
        tab.collapse(sub)
        XCTAssertFalse(tab.expandedFolders.contains(sub))
        XCTAssertTrue(tab.selection.isEmpty)
        XCTAssertTrue(tab.selected.isEmpty)
    }

    func testExtendedColumnsAndSortOptionsCoverPathFinderSet() {
        let columnTitles = Set(ListColumnID.alphabetical.map(\.menuTitle))
        let expectedColumns: Set<String> = [
            "Access", "Application", "Comments", "Date Added", "Date Created", "Date Last Opened",
            "Date Modified", "Extension", "Group", "Info", "Kind", "Label", "Owner", "Parent",
            "Path", "Rating", "Size", "Tags", "Version"
        ]
        XCTAssertTrue(expectedColumns.isSubset(of: columnTitles))

        let sortTitles = Set(BrowserSort.alphabetical.map(\.menuTitle))
        XCTAssertTrue(expectedColumns.union(["Name"]).isSubset(of: sortTitles))

        let sample = BrowserItem(
            url: URL(fileURLWithPath: "/tmp/ParentFolder/test.txt"),
            directory: false,
            link: false,
            size: 12,
            modified: .now,
            kind: "Plain Text Document",
            tagColors: [.red],
            tagNames: ["Urgent"],
            mode: 0o644
        )
        XCTAssertEqual(sample.accessLabel, "rw-r--r--")
        XCTAssertEqual(sample.labelName, "Red")
        XCTAssertEqual(sample.parentName, "ParentFolder")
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
