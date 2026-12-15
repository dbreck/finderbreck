import SwiftUI
import AppKit
import UniformTypeIdentifiers

@MainActor enum OpenWithResolver {
    private static var cachedApps: [URL] = []
    private static var cachedAppsTime: Date = .distantPast

    static func registeredApps(for urls: [URL]) -> (apps: [URL], defaultApp: URL?) {
        guard !urls.isEmpty else { return ([], nil) }
        var common: Set<URL>?
        var defaults: [URL?] = []
        for url in urls.prefix(20) {
            let found = Set(NSWorkspace.shared.urlsForApplications(toOpen: url).map(\.standardizedFileURL))
            common = common.map { $0.intersection(found) } ?? found
            defaults.append(NSWorkspace.shared.urlForApplication(toOpen: url)?.standardizedFileURL)
        }
        let firstDefault = defaults.first ?? nil
        let sharedDefault = defaults.allSatisfy { $0 == firstDefault } ? firstDefault : nil
        let sorted = (common ?? []).sorted {
            displayName(for: $0).localizedStandardCompare(displayName(for: $1)) == .orderedAscending
        }
        return (sorted, sharedDefault)
    }

    static func runningApps() -> [URL] {
        var seen = Set<String>()
        var result: [URL] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let url = app.bundleURL?.standardizedFileURL else { continue }
            if seen.insert(url.path).inserted { result.append(url) }
        }
        return result.sorted {
            displayName(for: $0).localizedStandardCompare(displayName(for: $1)) == .orderedAscending
        }
    }

    static func installedApplications() -> [URL] {
        if Date().timeIntervalSince(cachedAppsTime) < 30, !cachedApps.isEmpty {
            return cachedApps
        }
        let fm = FileManager.default
        let roots = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        ]
        var seen = Set<String>()
        var apps: [URL] = []
        for dir in roots {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for item in items where item.pathExtension.lowercased() == "app" {
                let std = item.standardizedFileURL
                if seen.insert(std.path).inserted { apps.append(std) }
            }
        }
        apps.sort { displayName(for: $0).localizedStandardCompare(displayName(for: $1)) == .orderedAscending }
        cachedApps = apps
        cachedAppsTime = Date()
        return apps
    }

    static func displayName(for appURL: URL) -> String {
        appURL.deletingPathExtension().lastPathComponent
    }

    static func menuIcon(for appURL: URL) -> NSImage {
        let raw = NSWorkspace.shared.icon(forFile: appURL.path)
        let copy = raw.copy() as? NSImage ?? raw
        copy.size = NSSize(width: 16, height: 16)
        return copy
    }

    static func open(_ urls: [URL], with appURL: URL, onError: ((String) -> Void)? = nil) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: .init()) { _, error in
            if let error {
                Task { @MainActor in onError?(error.localizedDescription) }
            }
        }
    }

    static func chooseOtherAndOpen(_ urls: [URL], onError: ((String) -> Void)? = nil) {
        guard !urls.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose an Application"
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK, let appURL = panel.url {
            open(urls, with: appURL, onError: onError)
        }
    }
}

/// Cascading "Open With ▸" submenu for SwiftUI context menus and toolbars.
struct OpenWithSubmenu: View {
    let urls: [URL]
    var onError: ((String) -> Void)? = nil

    var body: some View {
        let resolved = OpenWithResolver.registeredApps(for: urls)
        let running = OpenWithResolver.runningApps()
        let installed = OpenWithResolver.installedApplications()

        Menu("Open With") {
            Menu("Applications") {
                ForEach(installed, id: \.self) { app in
                    Button {
                        OpenWithResolver.open(urls, with: app, onError: onError)
                    } label: {
                        Label {
                            Text(OpenWithResolver.displayName(for: app))
                        } icon: {
                            Image(nsImage: OpenWithResolver.menuIcon(for: app))
                        }
                    }
                }
            }

            Menu("Running") {
                ForEach(running, id: \.self) { app in
                    Button {
                        OpenWithResolver.open(urls, with: app, onError: onError)
                    } label: {
                        Label {
                            Text(OpenWithResolver.displayName(for: app))
                        } icon: {
                            Image(nsImage: OpenWithResolver.menuIcon(for: app))
                        }
                    }
                }
            }

            Button("Other…") {
                OpenWithResolver.chooseOtherAndOpen(urls, onError: onError)
            }

            if let def = resolved.defaultApp {
                Divider()
                Button {
                    OpenWithResolver.open(urls, with: def, onError: onError)
                } label: {
                    Label {
                        Text("Open with \(OpenWithResolver.displayName(for: def)) (Default)")
                    } icon: {
                        Image(nsImage: OpenWithResolver.menuIcon(for: def))
                    }
                }
            }

            if !resolved.apps.isEmpty {
                Divider()
                ForEach(resolved.apps, id: \.self) { app in
                    let isDefault = app == resolved.defaultApp
                    Button {
                        OpenWithResolver.open(urls, with: app, onError: onError)
                    } label: {
                        Label {
                            Text(OpenWithResolver.displayName(for: app) + (isDefault ? " ✓" : ""))
                        } icon: {
                            Image(nsImage: OpenWithResolver.menuIcon(for: app))
                        }
                    }
                }
            }
        }
    }
}

/// Native AppKit cascading "Open With ▸" submenu with real 16pt icons, checkmarks, Applications & Running submenus.
@MainActor final class OpenWithNSMenuDelegate: NSObject, NSMenuDelegate {
    var urls: [URL] = []
    var onError: ((String) -> Void)?

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard !urls.isEmpty else { return }

        // Applications submenu
        let appsMenu = NSMenu()
        for app in OpenWithResolver.installedApplications() {
            appsMenu.addItem(makeAppItem(app, isDefault: false))
        }
        let appsParent = NSMenuItem(title: "Applications", action: nil, keyEquivalent: "")
        appsParent.submenu = appsMenu
        menu.addItem(appsParent)

        // Running submenu
        let runningMenu = NSMenu()
        for app in OpenWithResolver.runningApps() {
            runningMenu.addItem(makeAppItem(app, isDefault: false))
        }
        let runningParent = NSMenuItem(title: "Running", action: nil, keyEquivalent: "")
        runningParent.submenu = runningMenu
        menu.addItem(runningParent)

        // Other...
        let other = NSMenuItem(title: "Other…", action: #selector(chooseOther), keyEquivalent: "")
        other.target = self
        menu.addItem(other)

        let resolved = OpenWithResolver.registeredApps(for: urls)

        if let def = resolved.defaultApp {
            menu.addItem(.separator())
            let defItem = NSMenuItem(title: "Open with \(OpenWithResolver.displayName(for: def))", action: #selector(openWithApp(_:)), keyEquivalent: "")
            defItem.target = self
            defItem.representedObject = def
            defItem.image = OpenWithResolver.menuIcon(for: def)
            menu.addItem(defItem)
        }

        if !resolved.apps.isEmpty {
            menu.addItem(.separator())
            for app in resolved.apps {
                menu.addItem(makeAppItem(app, isDefault: app == resolved.defaultApp))
            }
        }
    }

    private func makeAppItem(_ app: URL, isDefault: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: OpenWithResolver.displayName(for: app), action: #selector(openWithApp(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = app
        item.image = OpenWithResolver.menuIcon(for: app)
        if isDefault { item.state = .on }
        return item
    }

    @objc private func openWithApp(_ sender: NSMenuItem) {
        guard let appURL = sender.representedObject as? URL else { return }
        OpenWithResolver.open(urls, with: appURL, onError: onError)
    }

    @objc private func chooseOther() {
        OpenWithResolver.chooseOtherAndOpen(urls, onError: onError)
    }
}
