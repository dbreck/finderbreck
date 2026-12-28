import SwiftUI
import AppKit
import FinderBreckCore

/// Folders waiting for the windows being opened to show them.
@MainActor enum NewWindows {
    private static var folders: [UUID: URL] = [:]
    static func hold(_ folder: URL) -> UUID { let id = UUID(); folders[id] = folder; return id }
    static func take(_ id: UUID) -> URL? { folders.removeValue(forKey: id) }
}
extension WorkspaceSnapshot {
    /// The same window arrangement around one folder, for a new window.
    func showing(_ folder: URL) -> WorkspaceSnapshot {
        let onRight = dual && activeRight == true, tabs = onRight ? rightTabs : leftTabs, index = (onRight ? rightIndex : leftIndex) ?? 0
        var next = self
        next.left = [folder.path]; next.leftIndex = 0; next.dual = false; next.activeRight = false
        next.leftTabs = tabs.flatMap { $0.indices.contains(index) ? $0[index] : $0.first }.map { tab in var tab = tab; tab.path = folder.path; tab.filter = ""; return [tab] }
        return next
    }
}

extension Workspace {
    // MARK: Share and information

    /// macOS's own list: AirDrop, Messages, Mail and whatever else is installed.
    func share(_ urls: [URL]) {
        guard !urls.isEmpty, let view = window?.contentView else { return }
        let picker = NSSharingServicePicker(items: urls)
        sharing = picker
        let button = window?.toolbar?.items.first { $0.itemIdentifier.rawValue == "file-actions" }?.view
        if let button, button.window != nil { picker.show(relativeTo: button.bounds, of: button, preferredEdge: .minY) }
        else { picker.show(relativeTo: NSRect(x: view.bounds.midX, y: view.isFlipped ? 1 : view.bounds.maxY - 1, width: 1, height: 1), of: view, preferredEdge: .minY) }
    }
    func shareMenuItem(for urls: [URL]) -> NSMenuItem {
        let picker = NSSharingServicePicker(items: urls)
        sharing = picker
        return picker.standardShareMenuItem
    }
    func setDesktopPicture(_ image: URL) {
        guard let screen = window?.screen ?? NSScreen.main else { return }
        do { try NSWorkspace.shared.setDesktopImageURL(image, for: screen); note("“\(image.lastPathComponent)” is now the desktop picture") }
        catch { message = "The desktop picture couldn’t be changed. \(error.localizedDescription)" }
    }

    // MARK: Ejecting

    /// The disk or server a folder is on. Nil for the startup disk, which appears in /Volumes only as a link.
    static func ejectable(_ folder: URL) -> URL? {
        let parts = folder.path.split(separator: "/", maxSplits: 2)
        guard parts.count >= 2, parts[0] == "Volumes" else { return nil }
        let volume = "/Volumes/\(parts[1])"
        return ServerConnection.isMounted(volume) ? URL(fileURLWithPath: volume, isDirectory: true) : nil
    }
    /// The selected disk, or the one being looked at.
    func ejectCurrent() {
        let tab = active.tab
        guard let volume = (tab.selected.first.map(\.url) ?? tab.url).pipe(Self.ejectable) else { message = "Nothing here can be ejected."; return }
        eject(volume)
    }
    func eject(_ volume: URL) {
        let name = volume.displayName, home = FileManager.default.homeDirectoryForCurrentUser
        // Tabs on the disk would be left pointing at nothing, and would keep it busy.
        for tab in left.tabs + right.tabs where tab.url.path == volume.path || tab.url.path.hasPrefix(volume.path + "/") { tab.navigate(home) }
        FileManager.default.unmountVolume(at: volume, options: [.allPartitionsAndEjectDisk, .withoutUI]) { error in
            Task { @MainActor in
                if let error { self.message = "“\(name)” couldn’t be ejected. \(error.localizedDescription)" } else { self.note("Ejected “\(name)”") }
            }
        }
    }

    // MARK: Trash

    static let trashFolder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
    /// Everything thrown away, hidden files included. Finder's own notes about the folder stay.
    nonisolated static func trashed(in folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { ![".DS_Store", ".localized"].contains($0.lastPathComponent) }
    }
    func emptyTrash(done: @escaping (String?) -> Void = { _ in }) {
        guard !busy else { message = "Wait for the running file operations to finish, then empty the Trash."; return }
        let folder = Self.trashFolder
        Task {
            do {
                let found = try await Task.detached(priority: .userInitiated) { try Self.trashed(in: folder) }.value
                guard !found.isEmpty else { note("The Trash is already empty"); return done(nil) }
                let alert = NSAlert(), count = "\(found.count) \(found.count == 1 ? "item" : "items")"
                alert.alertStyle = .critical
                alert.messageText = "Empty the Trash (\(count))?"
                alert.informativeText = "Everything in your Trash will be erased. This can’t be undone."
                alert.addButton(withTitle: "Empty Trash").hasDestructiveAction = true
                alert.addButton(withTitle: "Cancel")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                try await Task.detached(priority: .userInitiated) { for url in found { try FileManager.default.removeItem(at: url) } }.value
                note("Emptied the Trash (\(count))"); done(nil)
            } catch { if sheet == nil { message = error.localizedDescription }; done(error.localizedDescription) }
        }
    }

    // MARK: Selection

    func deselectAll() {
        let tab = active.tab
        if tab.viewMode == .columns { tab.selectInColumn([], directory: tab.selected.first?.url.deletingLastPathComponent() ?? tab.url) } else { tab.selection = [] }
    }
}
private extension URL { func pipe<T>(_ use: (URL) -> T) -> T { use(self) } }

/// The Help menu. Without it macOS offers a help book the app doesn't have.
struct HelpMenu: View {
    var body: some View {
        page("FinderBreck Website", "https://finderbreck.app")
        page("Keyboard Shortcuts", "https://finderbreck.app/#shortcuts")
        page("What’s New", "https://github.com/dbreck/finderbreck/releases/latest")
        Divider()
        page("Report a Problem…", "https://github.com/dbreck/finderbreck/issues/new")
    }
    private func page(_ title: String, _ address: String) -> some View { Button(title) { if let url = URL(string: address) { NSWorkspace.shared.open(url) } } }
}
