import XCTest
import AppKit
import SwiftUI
import Quartz
@testable import FinderBreck

@MainActor
final class ColumnInspectorInteractionTests: XCTestCase {
    private func pump(_ seconds: TimeInterval = 0.25) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func findViews<T: NSView>(of type: T.Type, in root: NSView) -> [T] {
        var result: [T] = []
        if let match = root as? T { result.append(match) }
        for sub in root.subviews {
            result.append(contentsOf: findViews(of: type, in: sub))
        }
        return result
    }

    func testColumnViewRemainsHitTestableAndFreeOfQLPreviewViewWhenInspectorOpen() {
        _ = NSApplication.shared
        let prefs = UserDefaults(suiteName: NSTemporaryDirectory() + "FinderBreckColInspector-\(UUID().uuidString)")!
        let rootDir = URL(fileURLWithPath: "/Users/dannybreckenridge/Applications/finderbreck")
        let workspace = Workspace(preferences: prefs, startPath: rootDir)
        workspace.dual = false
        workspace.left.tab.viewMode = .columns
        workspace.left.tab.columnRoot = rootDir
        workspace.left.tab.navigate(rootDir)
        workspace.inspector = false

        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 1440, height: 900),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        let hosting = NSHostingView(rootView: BrowserWindow(workspace: workspace))
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        pump(0.5)

        if let sources = workspace.left.tab.visible.first(where: { $0.name == "Sources" }) {
            workspace.left.tab.selectInColumn([sources], directory: rootDir)
        }
        pump(0.4)

        // Toggle Inspector on, off, and on again to stress-test layout stability
        workspace.inspector = true
        pump(0.5)
        workspace.inspector = false
        pump(0.2)
        workspace.inspector = true
        pump(0.5)

        // 1. Inspector must never embed QLPreviewView in the main browser window
        let qlViews = findViews(of: QLPreviewView.self, in: hosting)
        XCTAssertTrue(qlViews.isEmpty, "Inspector must not embed QLPreviewView inside BrowserWindow")

        // 2. Single-pane mode must not wrap the browser in NSSplitView
        let splitViews = findViews(of: NSSplitView.self, in: hosting)
        XCTAssertTrue(splitViews.isEmpty, "Single-pane BrowserWindow should use deterministic splitters without NSSplitView")

        // 3. Every column must use ColumnTableView and be directly hit-testable at its rows
        let tables = findViews(of: ColumnTableView.self, in: hosting)
            .sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
        XCTAssertGreaterThanOrEqual(tables.count, 2, "Expected at least 2 native ColumnTableViews")

        for (idx, table) in tables.enumerated() {
            XCTAssertGreaterThan(table.numberOfRows, 0, "Column \(idx) should have rows")
            let rowRect = table.rect(ofRow: 0)
            let winPoint = table.convert(NSPoint(x: rowRect.minX + 40, y: rowRect.midY), to: nil)
            let hit = window.contentView?.superview?.hitTest(winPoint)
            XCTAssertNotNil(hit, "Column \(idx) row 0 should be hit-testable when Inspector is open")
            let isInsideTable = hit.map { $0 === table || $0.isDescendant(of: table) } ?? false
            XCTAssertTrue(isInsideTable, "Column \(idx) hitTest should land inside ColumnTableView, got \(String(describing: hit))")
        }

        // 4. Selecting a row in Column 1 must update workspace selection while Inspector is open
        let col1 = tables[1]
        col1.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        pump(0.2)
        XCTAssertEqual(workspace.left.tab.selected.count, 1, "Selecting row 0 in Column 1 should update workspace selection")
        XCTAssertNotEqual(workspace.left.tab.selected.first?.name, "Sources", "Selection should switch to an item inside Sources")

        window.orderOut(nil)
    }
}
