import Foundation
import SwiftUI
import AppKit
import XCTest
@testable import FinderBreck

final class WindowFillTests: XCTestCase {
    func testDoubleClickFillsVisibleFrameAndTogglesBack() {
        let screen = NSRect(x: 0, y: 70, width: 1728, height: 1010)
        let original = NSRect(x: 120, y: 140, width: 1200, height: 760)

        let filled = WindowFillGeometry.nextFrame(current: original, visibleFrame: screen, savedRestore: nil)
        XCTAssertEqual(filled.target, screen)
        XCTAssertEqual(filled.updatedSavedRestore, original)

        let restored = WindowFillGeometry.nextFrame(current: filled.target, visibleFrame: screen, savedRestore: filled.updatedSavedRestore)
        XCTAssertEqual(restored.target, original)
        XCTAssertNil(restored.updatedSavedRestore)
    }

    func testRestoreClampsSavedFrameWhenScreenShrinks() {
        let smallerScreen = NSRect(x: 0, y: 50, width: 1280, height: 750)
        let hugePrior = NSRect(x: 900, y: 600, width: 1600, height: 900)

        let restored = WindowFillGeometry.nextFrame(current: smallerScreen, visibleFrame: smallerScreen, savedRestore: hugePrior)
        XCTAssertLessThanOrEqual(restored.target.width, smallerScreen.width)
        XCTAssertLessThanOrEqual(restored.target.height, smallerScreen.height)
        XCTAssertGreaterThanOrEqual(restored.target.minX, smallerScreen.minX)
        XCTAssertGreaterThanOrEqual(restored.target.minY, smallerScreen.minY)
        XCTAssertLessThanOrEqual(restored.target.maxX, smallerScreen.maxX)
        XCTAssertLessThanOrEqual(restored.target.maxY, smallerScreen.maxY)
    }

    func testRestoreFromAlreadyFilledWithoutPriorUsesCenteredDefault() {
        let screen = NSRect(x: 0, y: 70, width: 1728, height: 1010)
        let restored = WindowFillGeometry.nextFrame(current: screen, visibleFrame: screen, savedRestore: nil)
        XCTAssertLessThan(restored.target.width, screen.width)
        XCTAssertLessThan(restored.target.height, screen.height)
        XCTAssertEqual(restored.target.midX, screen.midX, accuracy: 1.0)
        XCTAssertEqual(restored.target.midY, screen.midY, accuracy: 1.0)
    }

    @MainActor
    func testDualPaneStaysBelowToolbarInSideBySideAndStackedModes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fb-dual-safe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let prefs = UserDefaults(suiteName: NSTemporaryDirectory() + "DualSafe.\(UUID())")!
        let ws = Workspace(preferences: prefs, startPath: root)
        ws.left.tab.viewMode = .list
        ws.right.tab.viewMode = .list

        let win = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 1200, height: 720),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: BrowserWindow(workspace: ws).preferredColorScheme(.dark))
        host.sceneBridgingOptions = [.all]
        win.contentView = host
        ws.window = win
        win.orderFrontRegardless()
        defer { win.close() }

        func scrollViews(in view: NSView) -> [FileScrollView] {
            (view is FileScrollView ? [view as! FileScrollView] : []) + view.subviews.flatMap(scrollViews)
        }
        func hasSplitView(in view: NSView) -> Bool {
            view is NSSplitView || view.subviews.contains(where: hasSplitView)
        }

        for stacked in [false, true] {
            ws.dual = true
            ws.stackedPanes = stacked
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
            XCTAssertFalse(hasSplitView(in: host), "Dual pane must not use AppKit NSSplitView (stacked=\(stacked))")
            let tables = scrollViews(in: host)
            XCTAssertEqual(tables.count, 2, "Expected two file panes in dual mode (stacked=\(stacked))")
            let safeTop = win.contentLayoutRect.maxY
            for table in tables {
                let topInWindow = table.convert(table.bounds, to: nil).maxY
                // Both panes have tabs + path bar + controls above their file list; the file list must never tuck under the toolbar.
                XCTAssertLessThan(topInWindow, safeTop - 40, "Pane file list tucked under toolbar (stacked=\(stacked))")
            }
        }
    }

    @MainActor
    func testDualPaneToolbarMenuReflectsArrangementChanges() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fb-dual-menu-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let prefs = UserDefaults(suiteName: NSTemporaryDirectory() + "DualMenu.\(UUID())")!
        let ws = Workspace(preferences: prefs, startPath: root)
        ws.dual = true
        ws.stackedPanes = false

        let win = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 1200, height: 720),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: BrowserWindow(workspace: ws).preferredColorScheme(.dark))
        host.sceneBridgingOptions = [.all]
        win.contentView = host
        ws.window = win
        win.orderFrontRegardless()
        defer { win.close() }

        func findMenus(in view: NSView) -> [NSMenu] {
            var found: [NSMenu] = []
            if let m = view.menu { found.append(m) }
            if let seg = view as? NSSegmentedControl {
                for i in 0..<seg.segmentCount { if let m = seg.menu(forSegment: i) { found.append(m) } }
            }
            if let pop = view as? NSPopUpButton, let m = pop.menu { found.append(m) }
            return found + view.subviews.flatMap(findMenus)
        }
        func findDualMenu() -> NSMenu? {
            guard let item = win.toolbar?.items.first(where: { $0.itemIdentifier.rawValue == "dual-pane" }) else { return nil }
            if let m = (item as? NSMenuToolbarItem)?.menu { return m }
            if let m = item.menuFormRepresentation?.submenu { return m }
            if let v = item.view { return findMenus(in: v).first }
            return nil
        }

        func itemState(_ title: String) -> NSControl.StateValue? {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
            guard let menu = findDualMenu() else { return nil }
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.update()
            return menu.items.first(where: { $0.title == title })?.state
        }

        XCTAssertEqual(itemState("Two Panes"), .on)
        XCTAssertEqual(itemState("Side by Side"), .on)
        XCTAssertEqual(itemState("Stacked"), .off)

        ws.stackedPanes = true
        XCTAssertEqual(itemState("Side by Side"), .off)
        XCTAssertEqual(itemState("Stacked"), .on)

        ws.stackedPanes = false
        ws.dual = false
        XCTAssertEqual(itemState("Two Panes"), .off)
        XCTAssertEqual(itemState("Side by Side"), .on)
        XCTAssertEqual(itemState("Stacked"), .off)
    }

    @MainActor
    func testDualPaneToggleSurvivesCustomizedToolbarWithExtraOptionalItems() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fb-custom-tb-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let toolbarKey = "NSToolbar Configuration finderbreck-main-toolbar"
        let priorConfig = UserDefaults.standard.object(forKey: toolbarKey)
        let customIdentifiers = [
            "back", "forward", "view", "dual-pane", "file-actions", "new-folder",
            "copy-path", "quick-look", "trash-delete", "queue", "find", "terminal-shelf",
            "tab-sets", "tools", "inspector", "convert-image", "size-browser", "compare"
        ]
        UserDefaults.standard.set([
            "TB Default Item Identifiers": [
                "back", "forward", "view", "dual-pane", "new-folder", "copy-path",
                "quick-look", "trash-delete", "file-actions", "find", "terminal-shelf",
                "tab-sets", "compare", "tools", "inspector", "convert-image"
            ],
            "TB Display Mode": 1,
            "TB Icon Size Mode": 1,
            "TB Is Shown": 1,
            "TB Item Identifiers": customIdentifiers,
            "TB Size Mode": 1
        ], forKey: toolbarKey)
        defer {
            if let priorConfig {
                UserDefaults.standard.set(priorConfig, forKey: toolbarKey)
            } else {
                UserDefaults.standard.removeObject(forKey: toolbarKey)
            }
        }

        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let prefs = UserDefaults(suiteName: NSTemporaryDirectory() + "CustomTB.\(UUID())")!
        let ws = Workspace(preferences: prefs, startPath: root)
        ws.dual = true
        ws.stackedPanes = false

        let win = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 1200, height: 720),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: BrowserWindow(workspace: ws).preferredColorScheme(.dark))
        host.sceneBridgingOptions = [.all]
        win.contentView = host
        ws.window = win
        win.orderFrontRegardless()
        defer { win.close() }

        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        ws.stackedPanes = true
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        ws.dual = false
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        ws.dual = true
        ws.stackedPanes = false
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))

        XCTAssertNotNil(win.toolbar?.items.first(where: { $0.itemIdentifier.rawValue == "dual-pane" }))
    }
}
