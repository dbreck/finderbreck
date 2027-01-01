import Foundation
import SwiftUI
import AppKit
import XCTest
@testable import FinderBreck
@testable import FinderBreckCore

final class ToolbarColorsTests: XCTestCase {
    private final class OffscreenKeyWindow: NSWindow {
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
        override var canBecomeKey: Bool { true }
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
    }
    @MainActor
    func testToolbarColorPersistenceAndPresets() throws {
        let suiteName = NSTemporaryDirectory() + "ToolbarColors.\(UUID())"
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { prefs.removePersistentDomain(forName: suiteName) }

        let theme = AppTheme(preferences: prefs)
        XCTAssertTrue(theme.toolbarButtonColors.isEmpty)
        XCTAssertEqual(theme.toolbarColorStyle, .icon)

        theme.setToolbarColor("#10b981", for: "new-folder")
        theme.setToolbarColor("#EF4444", for: "trash-delete")
        theme.toolbarColorStyle = .tinted

        let reloaded = AppTheme(preferences: prefs)
        XCTAssertEqual(reloaded.toolbarButtonColors["new-folder"], "#10B981")
        XCTAssertEqual(reloaded.toolbarButtonColors["trash-delete"], "#EF4444")
        XCTAssertEqual(reloaded.toolbarColorStyle, .tinted)
        XCTAssertNotNil(reloaded.toolbarColor(for: "new-folder"))
        XCTAssertNotNil(reloaded.toolbarNSColor(for: "trash-delete"))

        // Removing a single button color leaves others intact
        reloaded.setToolbarColor(nil, for: "new-folder")
        XCTAssertNil(reloaded.toolbarButtonColors["new-folder"])
        XCTAssertEqual(reloaded.toolbarButtonColors["trash-delete"], "#EF4444")

        // Presets cover every descriptor and parse to valid NSColor values
        let allIDs = Set(ToolbarButtonDescriptor.all.map(\.id))
        for preset in [ToolbarColorPalette.colorCoded, ToolbarColorPalette.byRole] {
            XCTAssertEqual(Set(preset.keys), allIDs)
            for hex in preset.values {
                XCTAssertNotNil(NSColor(hexString: hex), "Invalid hex in preset: \(hex)")
                XCTAssertNotNil(Color(hex: hex), "Invalid SwiftUI hex in preset: \(hex)")
            }
        }

        reloaded.applyToolbarPreset(ToolbarColorPalette.colorCoded)
        XCTAssertEqual(reloaded.toolbarButtonColors.count, allIDs.count)

        reloaded.resetToolbarColors()
        XCTAssertTrue(reloaded.toolbarButtonColors.isEmpty)
    }

    func testAllToolbarDescriptorSymbolsExist() {
        for item in ToolbarButtonDescriptor.all {
            XCTAssertNotNil(
                NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil),
                "Missing SF Symbol \(item.symbol) for toolbar item \(item.id)"
            )
        }
    }

    @MainActor
    func testToolbarColorApplicationAndCustomizedToolbarStability() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fb-tb-colors-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let savedColors = AppTheme.shared.toolbarButtonColors
        let savedStyle = AppTheme.shared.toolbarColorStyle
        defer {
            AppTheme.shared.toolbarButtonColors = savedColors
            AppTheme.shared.toolbarColorStyle = savedStyle
        }

        let toolbarKey = "NSToolbar Configuration finderbreck-main-toolbar"
        let priorConfig = UserDefaults.standard.object(forKey: toolbarKey)
        let customIdentifiers = [
            "back", "forward", "view", "dual-pane", "file-actions", "new-folder",
            "copy-path", "quick-look", "trash-delete", "queue", "find", "terminal-shelf",
            "tab-sets", "tools", "inspector", "convert-image", "convert-video", "size-browser", "compare"
        ]
        UserDefaults.standard.set([
            "TB Default Item Identifiers": [
                "back", "forward", "view", "dual-pane", "new-folder", "copy-path",
                "quick-look", "trash-delete", "file-actions", "find", "terminal-shelf",
                "tab-sets", "compare", "tools", "inspector", "convert-image", "convert-video"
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
        let prefs = UserDefaults(suiteName: NSTemporaryDirectory() + "TBColorsWin.\(UUID())")!
        let ws = Workspace(preferences: prefs, startPath: root)
        ws.dual = true

        let win = OffscreenKeyWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 1440, height: 760),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingView(rootView: BrowserWindow(workspace: ws).preferredColorScheme(.dark))
        host.sceneBridgingOptions = [.all]
        win.contentView = host
        ws.window = win
        win.orderFrontRegardless()
        defer { win.close() }

        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))

        // Apply Icon Color preset and verify no crash + convert-video item exists
        AppTheme.shared.toolbarColorStyle = .icon
        AppTheme.shared.applyToolbarPreset(ToolbarColorPalette.colorCoded)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))

        let shotDir = ProcessInfo.processInfo.environment["FINDERBRECK_VERIFY_SHOTS"]
        if let shotDir {
            try FileManager.default.createDirectory(atPath: shotDir, withIntermediateDirectories: true)
            captureWindow(win, to: URL(fileURLWithPath: shotDir).appendingPathComponent("toolbar-icon-mode.png"))
        }

        // Switch to Colored Button mode and toggle dual/stacked panes
        AppTheme.shared.toolbarColorStyle = .tinted
        ws.stackedPanes = true
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))

        if let shotDir {
            captureWindow(win, to: URL(fileURLWithPath: shotDir).appendingPathComponent("toolbar-tinted-mode.png"))
            captureSheet(ToolbarColorsSheet(), size: NSSize(width: 620, height: 560), to: URL(fileURLWithPath: shotDir).appendingPathComponent("toolbar-colors-sheet.png"))
            let sampleMov = root.appendingPathComponent("demo-recording.mov")
            try? Data("demo".utf8).write(to: sampleMov)
            captureSheet(
                VideoConversionSheet(workspace: ws, request: VideoConversionRequest(urls: [sampleMov], destination: root)),
                size: NSSize(width: 760, height: 480),
                to: URL(fileURLWithPath: shotDir).appendingPathComponent("video-conversion-sheet.png")
            )
        }

        ws.dual = false
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        AppTheme.shared.resetToolbarColors()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))

        XCTAssertNotNil(win.toolbar?.items.first(where: { $0.itemIdentifier.rawValue == "convert-video" }))
        XCTAssertNotNil(win.toolbar?.items.first(where: { $0.itemIdentifier.rawValue == "dual-pane" }))
    }

    @MainActor
    private func captureWindow(_ window: NSWindow, to url: URL) {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
              let image = unsafeBitCast(symbol, to: Capture.self)(.null, 1 << 3, UInt32(window.windowNumber), 1 << 0)?.takeRetainedValue(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
        try? data.write(to: url)
    }

    @MainActor
    private func captureSheet<V: View>(_ view: V, size: NSSize, to url: URL) {
        let win = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named: .darkAqua)
        win.contentView = NSHostingView(rootView: view.preferredColorScheme(.dark))
        win.orderFrontRegardless()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
        captureWindow(win, to: url)
        win.close()
    }
}
