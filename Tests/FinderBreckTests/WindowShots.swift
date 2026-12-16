import XCTest
import SwiftUI
import AppKit
@testable import FinderBreck
@testable import FinderBreckCore

/// Draws the real window, off screen and with its own preferences, and saves pictures of it.
/// The way to look at the interface without touching a running copy of the app:
///
///     FINDERBRECK_SHOTS="/folder/for/pictures" FINDERBRECK_SHOTS_OF="/folder/to/browse" swift test --filter WindowShots
@MainActor final class WindowShots: XCTestCase {
    private var window: NSWindow!
    private var workspace: Workspace!
    private var output: URL!

    /// AppKit keeps windows on a screen unless told otherwise.
    private final class OffscreenWindow: NSWindow {
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
        override var canBecomeKey: Bool { true }
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
    }

    func testShots() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["FINDERBRECK_SHOTS"], let root = environment["FINDERBRECK_SHOTS_OF"] else { throw XCTSkip("Set FINDERBRECK_SHOTS and FINDERBRECK_SHOTS_OF to draw the window.") }
        output = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let folder = URL(fileURLWithPath: root, isDirectory: true)
        workspace = Workspace(preferences: UserDefaults(suiteName: NSTemporaryDirectory() + "WindowShots.\(UUID())")!, startPath: folder)
        open(size: NSSize(width: 1440, height: 880))
        defer { window.close() }

        let left = workspace.left.tab, options = ViewOptions.shared
        let images = folder.appendingPathComponent("site/public/images")
        workspace.right.tab.navigate(images); workspace.right.tab.viewMode = .icons
        left.navigate(folder.appendingPathComponent("site"))
        left.viewMode = .list
        wait(1.2)
        if let first = left.visible.first(where: { $0.name == "README.md" }) { left.selection = [first.url] }
        shoot("1-list-and-icons")

        left.viewMode = .columns; left.navigate(folder)
        wait(0.6)
        if let link = left.visible.first(where: { $0.name == "Shortcuts" }) { left.selectInColumn([link], directory: folder, among: left.visible); wait(0.6) }
        if let link = left.visible.first(where: { $0.name == "Images" }) { left.selectInColumn([link], directory: left.url, among: left.visible); wait(0.8) }
        shoot("2-columns-through-link")

        workspace.showingPalette = true; wait(0.6); shoot("3-palette")
        workspace.showingPalette = false
        left.viewMode = .list; wait(0.4)
        workspace.showingViewOptions = true; wait(0.8); shoot("4-view-options", NSApp.windows.first { $0.parent === window && $0.isVisible })
        workspace.showingViewOptions = false

        workspace.dual = false; left.viewMode = .list; left.navigate(folder.appendingPathComponent("site"))
        let zoom = options.zoom; options.zoom = 1.4; defer { options.zoom = zoom }
        wait(0.8); shoot("5-zoomed")
        options.zoom = zoom
        left.navigate(folder.appendingPathComponent("Shortcuts")); wait(0.4)
        if let broken = left.visible.first(where: { $0.name == "Old Project" }) { left.navigate(broken.url) }
        wait(0.6); shoot("6-broken-link")
        shootSettings()
    }
    private func shootSettings() {
        shootSettings("7-settings-general", SettingsView())
        // The groups Settings shares with the View Options panel, drawn the way Settings draws them.
        shootSettings("8-settings-view", Form {
            Section("Everything") { InterfaceOptions() }
            Section("List View") { ItemOptions(mode: .list) }
            Section("Icon View") { ItemOptions(mode: .icons) }
        }.formStyle(.grouped), height: 640)
    }
    private func shootSettings(_ name: String, _ view: some View, height: CGFloat = 460) {
        let settings = OffscreenWindow(contentRect: NSRect(x: -4000, y: -4000, width: 540, height: height), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        settings.isReleasedWhenClosed = false; settings.appearance = NSAppearance(named: .darkAqua)
        settings.contentView = NSHostingView(rootView: view.preferredColorScheme(.dark))
        settings.setFrameOrigin(NSPoint(x: -4000, y: -4000)); settings.orderFrontRegardless(); wait(0.6)
        shoot(name, settings); settings.close()
    }

    private func open(size: NSSize) {
        let host = NSHostingView(rootView: BrowserWindow(workspace: workspace).preferredColorScheme(.dark))
        host.sceneBridgingOptions = [.all]
        window = OffscreenWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        workspace.window = window
        window.setFrame(NSRect(origin: NSPoint(x: -4000, y: -4000), size: size), display: true)
        window.orderFrontRegardless()
        wait(1)
    }
    private func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
    /// Asks the window server for this window alone. An app may always see its own windows, and nothing has to be on screen.
    private func picture(of window: NSWindow) -> CGImage? {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        // optionIncludingWindow, boundsIgnoreFraming
        return unsafeBitCast(symbol, to: Capture.self)(.null, 1 << 3, UInt32(window.windowNumber), 1 << 0)?.takeRetainedValue()
    }
    private func shoot(_ name: String, _ target: NSWindow? = nil) {
        wait(0.2)
        let file = output.appendingPathComponent(name + ".png")
        guard let image = picture(of: target ?? window), let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return XCTFail("No picture of \(name)") }
        try? data.write(to: file)
        print("SHOT \(file.path) \(image.width)x\(image.height)")
    }
}
