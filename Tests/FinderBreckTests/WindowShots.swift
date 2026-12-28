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

    /// Captures clean fictional-workspace marketing screenshots for finderbreck.app.
    /// Run with: FINDERBRECK_MARKETING_SHOTS="/path/to/out" swift test --filter WindowShots/testMarketingShots
    func testMarketingShots() throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["FINDERBRECK_MARKETING_SHOTS"] else {
            throw XCTSkip("Set FINDERBRECK_MARKETING_SHOTS to capture marketing screenshots.")
        }
        output = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        let demoRoot = URL(fileURLWithPath: "/tmp/Projects", isDirectory: true)
        try? FileManager.default.removeItem(at: demoRoot)
        let project = demoRoot.appendingPathComponent("northstar-theme", isDirectory: true)
        let assets = project.appendingPathComponent("assets", isDirectory: true)
        let components = project.appendingPathComponent("components", isDirectory: true)
        let styles = project.appendingPathComponent("styles", isDirectory: true)
        let docs = project.appendingPathComponent("docs", isDirectory: true)
        let otherSite = demoRoot.appendingPathComponent("solstice-kit", isDirectory: true)
        let archive = demoRoot.appendingPathComponent("brand-assets", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: demoRoot) }

        for dir in [assets, components, styles, docs, otherSite, archive] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        // Copy real studio artwork from web/assets so Media Inspector extracts real dimensions & vivid hex swatches
        let repoWebAssets = URL(fileURLWithPath: "/Users/dannybreckenridge/Applications/finderbreck/web/assets")
        for (src, dst) in [
            ("inspector-preview.jpg", "hero-banner.jpg"),
            ("hero-showcase.jpg", "studio-render.jpg"),
            ("app-icon.png", "brand-icon.png")
        ] {
            let from = repoWebAssets.appendingPathComponent(src)
            if FileManager.default.fileExists(atPath: from.path) {
                try? FileManager.default.copyItem(at: from, to: assets.appendingPathComponent(dst))
            }
        }
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 120">
          <rect width="120" height="120" rx="26" fill="#14161D"/>
          <path d="M60 22L72 48L98 60L72 72L60 98L48 72L22 60L48 48Z" fill="#E63080"/>
        </svg>
        """
        try svg.write(to: assets.appendingPathComponent("brand-mark.svg"), atomically: true, encoding: .utf8)
        try "export function HeroSection() {\n  return <section className=\"hero\" />;\n}\n"
            .write(to: components.appendingPathComponent("HeroSection.tsx"), atomically: true, encoding: .utf8)
        try "export function PaletteStrip() {\n  return <div className=\"swatches\" />;\n}\n"
            .write(to: components.appendingPathComponent("PaletteStrip.tsx"), atomically: true, encoding: .utf8)
        try ":root {\n  --accent: #e63080;\n  --surface: #13151b;\n}\n"
            .write(to: styles.appendingPathComponent("tokens.css"), atomically: true, encoding: .utf8)
        try "<?php\n// Northstar child theme setup\n"
            .write(to: project.appendingPathComponent("functions.php"), atomically: true, encoding: .utf8)
        try "{\"name\": \"northstar-theme\", \"version\": \"2.4.0\"}\n"
            .write(to: project.appendingPathComponent("theme.json"), atomically: true, encoding: .utf8)

        let readmeContent = """
        ---
        project: northstar-theme
        release: v2.4.0
        status: ready
        ---

        # Northstar Launch Notes

        Preview, search with `⌘F`, copy clean plain text with `⌘C`, or click **Edit** to format and save right inside Quick Look.

        ## Pre-Launch Checklist

        - [x] Export hero photography to **WebP** & **AVIF** (`1600w`)
        - [x] Verify **Display P3** palette tokens in `styles/tokens.css`
        - [ ] Tag release build and push to production

        > Tip: Switch between **Formatted** and **Raw** at any time without losing your cursor or undo history.

        ```swift
        let palette = ["#E63080", "#15171C", "#38BDF8", "#34D399"]
        ```
        """
        let readmeURL = project.appendingPathComponent("README.md")
        try readmeContent.write(to: readmeURL, atomically: true, encoding: .utf8)
        try "# Architecture\n\nModular layout tokens and component primitives.\n"
            .write(to: docs.appendingPathComponent("architecture.md"), atomically: true, encoding: .utf8)

        // Initialize a real git repo with an initial commit + 1 modified file so the status bar shows `main 1`
        func runGit(_ args: [String]) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            p.arguments = args
            p.currentDirectoryURL = project
            try? p.run(); p.waitUntilExit()
        }
        runGit(["init", "-q", "-b", "main"])
        runGit(["config", "user.name", "Studio"])
        runGit(["config", "user.email", "studio@example.com"])
        runGit(["add", "-A"])
        runGit(["commit", "-q", "-m", "Initial theme setup"])
        try ":root {\n  --accent: #e63080;\n  --surface: #13151b;\n  --radius: 10px;\n}\n"
            .write(to: styles.appendingPathComponent("tokens.css"), atomically: true, encoding: .utf8)

        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)

        let savedFavs = FavoritesStore.shared.nodes
        let savedDevicesCollapsed = FavoritesStore.shared.devicesCollapsed
        let savedRecentCollapsed = FavoritesStore.shared.recentCollapsed
        defer {
            FavoritesStore.shared.nodes = savedFavs
            FavoritesStore.shared.devicesCollapsed = savedDevicesCollapsed
            FavoritesStore.shared.recentCollapsed = savedRecentCollapsed
        }
        FavoritesStore.shared.devicesCollapsed = true
        FavoritesStore.shared.recentCollapsed = true
        FavoritesStore.shared.nodes = [
            .group("Projects", iconMode: .symbol("sparkles"), tintHex: "#E63080", children: [
                .folder("Northstar Theme", path: project.path, iconMode: .symbol("folder.fill"), tintHex: "#E63080"),
                .folder("Solstice Kit", path: otherSite.path, iconMode: .symbol("cube.fill"), tintHex: "#38BDF8"),
                .folder("Brand Assets", path: archive.path, iconMode: .symbol("photo.stack.fill"), tintHex: "#34D399")
            ]),
            .group("Quick Jumps", iconMode: .symbol("bolt.fill"), tintHex: "#F59E0B", children: [
                .folder("Assets", path: assets.path, iconMode: .symbol("photo.fill"), tintHex: "#A855F7"),
                .folder("Components", path: components.path, iconMode: .symbol("chevron.left.forwardslash.chevron.right"), tintHex: "#38BDF8"),
                .folder("Styles", path: styles.path, iconMode: .symbol("paintbrush.fill"), tintHex: "#F43F5E"),
                .folder("Docs", path: docs.path, iconMode: .symbol("doc.text.fill"), tintHex: "#94A3B8")
            ])
        ]

        let prefs = UserDefaults(suiteName: NSTemporaryDirectory() + "MarketingShots.\(UUID())")!
        workspace = Workspace(preferences: prefs, startPath: demoRoot)
        workspace.dual = false
        workspace.inspector = true
        workspace.shellVisible = false
        workspace.left.add(docs)
        workspace.left.add(components)
        workspace.left.activeID = workspace.left.tabs[0].id
        open(size: NSSize(width: 1440, height: 860))
        defer { QuickLook.shared.close(); window.close() }

        // 1. Columns + Media Inspector with real extracted hex swatches
        let left = workspace.left.tab
        left.viewMode = .columns
        left.columnRoot = demoRoot
        left.navigate(demoRoot)
        wait(0.8)
        if let p = left.visible.first(where: { $0.name == "northstar-theme" }) {
            left.selectInColumn([p], directory: demoRoot, among: left.visible); wait(0.6)
        }
        if let a = left.visible.first(where: { $0.name == "assets" }) {
            left.selectInColumn([a], directory: project, among: left.visible); wait(0.6)
        }
        if let hero = left.visible.first(where: { $0.name == "hero-banner.jpg" }) {
            left.selectInColumn([hero], directory: assets, among: left.visible); wait(1.0)
        }
        shoot("1-columns-inspector")

        // 2. Dual Pane: Expandable List View (left) + Icon View (right)
        workspace.inspector = false
        workspace.dual = true
        workspace.stackedPanes = false
        left.viewMode = .list
        left.navigate(project)
        workspace.right.tab.viewMode = .icons
        workspace.right.tab.navigate(assets)
        wait(0.9)
        if let aItem = left.visible.first(where: { $0.name == "assets" }) {
            left.expand(aItem.url)
        }
        wait(0.8)
        if let r = left.visible.first(where: { $0.name == "README.md" }) {
            left.selection = [r.url]
        }
        wait(0.6)
        shoot("2-dual-list")

        // 3. Embedded Terminal + Command Palette (⌘K)
        workspace.dual = false
        workspace.inspector = true
        workspace.shellVisible = true
        left.viewMode = .columns
        left.navigate(project)
        wait(0.8)
        if let readmeItem = left.visible.first(where: { $0.name == "README.md" }) {
            left.selectInColumn([readmeItem], directory: project, among: left.visible)
        }
        wait(0.8)
        workspace.showingPalette = true
        wait(0.6)
        shoot("3-terminal-palette")
        workspace.showingPalette = false
        workspace.shellVisible = false
        wait(0.4)

        // 4. Real Quick Look Formatted Markdown Preview Window
        QuickLook.shared.show([readmeURL])
        wait(0.8)
        if let qlPanel = NSApp.windows.first(where: { $0 !== window && $0.title == "README.md" }) {
            (qlPanel as? NSPanel)?.hidesOnDeactivate = false
            qlPanel.appearance = NSAppearance(named: .darkAqua)
            qlPanel.setContentSize(NSSize(width: 920, height: 620))
            qlPanel.orderFrontRegardless()
            wait(0.8)
            shoot("4-quicklook-markdown", qlPanel)
        }
        QuickLook.shared.close()
        wait(0.3)

        // 5. View Options (⌘J) floating panel over List View
        workspace.inspector = false
        left.viewMode = .list
        left.navigate(project)
        wait(0.5)
        workspace.showingViewOptions = true
        wait(0.8)
        if let voWin = NSApp.windows.first(where: { $0.parent === window && $0.isVisible }) {
            voWin.appearance = NSAppearance(named: .darkAqua)
            wait(0.3)
            shoot("5-view-options", voWin)
        }
        workspace.showingViewOptions = false
    }
    private func shootSettings() {
        shootSettings("7-settings-general", SettingsView())
        // The groups Settings shares with the View Options panel, drawn the way Settings draws them.
        shootSettings("8-settings-view", Form {
            Section("Everything") { InterfaceOptions() }
            Section("List View") { ItemOptions(mode: .list) }
            Section("Icon View") { ItemOptions(mode: .icons) }
        }.formStyle(.grouped), height: 640)
        let servers = ServerList(preferences: UserDefaults(suiteName: NSTemporaryDirectory() + "WindowShots.\(UUID())")!)
        for address in ["smb://studio-nas/Projects", "smb://192.168.1.20/Backups", "smb://dan@danlinux/My Files"] { if let server = try? ServerAddress(address) { servers.connected(server) } }
        servers.toggleKept(servers.entries[0])
        shootSettings("9-connect-to-server", ConnectServerSheet(workspace: workspace, request: ServerRequest(), list: servers).background(.background), height: 420)
        shootSettings("10-connect-refused", ConnectServerSheet(workspace: workspace, request: ServerRequest(address: "sftp://danlinux", immediately: true), list: servers).background(.background), height: 420)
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
