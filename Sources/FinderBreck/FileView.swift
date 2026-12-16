import SwiftUI
import AppKit
import FinderBreckCore

/// How files look. A change redraws them.
struct FileLook: Equatable {
    let metrics: RowMetrics
    /// A second line under the name in Icon View.
    let details: Bool
    let zoom: CGFloat
    let thumbnails: Bool, relativeDates: Bool, alternating: Bool
    let accent: AccentPreset
    let tintedFolders: Bool
    let git: FolderGitState?

    @MainActor private init(metrics: RowMetrics, details: Bool, git: FolderGitState?) {
        let options = ViewOptions.shared, theme = AppTheme.shared
        self.metrics = metrics; self.details = details; zoom = options.zoom
        thumbnails = options.thumbnails; relativeDates = options.relativeDates; alternating = options.alternatingRows
        accent = theme.accent; tintedFolders = theme.tintOrdinaryFolders
        self.git = options.gitColors ? git : nil
    }
    @MainActor init(_ style: RowStyle, git: FolderGitState?) { self.init(metrics: ViewOptions.shared.metrics(style), details: false, git: git) }
    @MainActor init(_ style: GridStyle, git: FolderGitState?) { self.init(metrics: ViewOptions.shared.metrics(style), details: style.showsDetails, git: git) }
}

/// One-time requests from the model, acted on when they change.
struct ViewRequests: Equatable {
    /// This is where the keyboard should be.
    var wantsFocus = false
    /// Bumped to take the keyboard even from a text field.
    var focus = 0
    /// Bumped to scroll the selection into view.
    var reveal = 0
    /// The path of a name to start editing.
    var rename: String?
}

/// A cell whose name can be edited where it is shown.
@MainActor protocol NameEditor: NSView {
    var typedName: String { get }
    func beginEditing(_ item: BrowserItem, delegate: NSTextFieldDelegate)
    /// True when the keyboard was still in the name.
    func endEditing() -> Bool
}

/// What List, Columns and Icons share: the keyboard, renaming in place, menus and drags out.
@MainActor class FileViewController: NSObject, NSTextFieldDelegate, NSMenuDelegate {
    var commands: FileCommands
    var look: FileLook?
    /// The table or grid.
    private(set) weak var files: NSView?
    /// Names shown before the disk has caught up with a rename.
    var typedNames: [URL: String] = [:]
    /// The rows changed while a name was being typed.
    var behind = false
    private var requests = ViewRequests(reveal: -1)

    init(_ commands: FileCommands) { self.commands = commands }
    func adopt(_ view: NSView) {
        files = view
        let menu = NSMenu(); menu.delegate = self; view.menu = menu
    }

    // MARK: For subclasses

    /// Everything listed, in display order.
    var listed: [BrowserItem] { [] }
    /// The chosen files, in display order.
    var chosen: [BrowserItem] { [] }
    func item(_ index: Int) -> BrowserItem? { nil }
    func index(of url: URL) -> Int? { nil }
    func choose(_ index: Int) {}
    func scroll(to index: Int) {}
    /// Scrolled into view, and nil when that isn't possible.
    func editor(at index: Int) -> NameEditor? { nil }
    func redraw(_ url: URL) {}
    /// Shows whatever changed while a name was being typed.
    func catchUp() {}
    /// Left and right. False leaves them to the view.
    func step(_ direction: Int) -> Bool { false }
    /// The file under the pointer when a menu opens.
    var clicked: Int { -1 }

    // MARK: Requests

    /// `waiting` while the selected files haven't arrived in this listing yet.
    func fulfil(_ next: ViewRequests, waiting: Bool) {
        if requests.reveal != next.reveal, !waiting {
            requests.reveal = next.reveal
            if let first = chosen.first.flatMap({ index(of: $0.url) }) { scroll(to: first) }
        }
        takeFocus(next)
        if let path = next.rename, chosen.count == 1, chosen[0].url.path == path {
            // Editing changes the model, which can't happen while SwiftUI is updating.
            DispatchQueue.main.async { [weak self] in
                guard let self, commands.tab.renameRequest == path, let item = chosen.first, item.url.path == path, let index = index(of: item.url) else { return }
                commands.tab.renameRequest = nil
                beginRename(index)
            }
        }
    }
    private func takeFocus(_ next: ViewRequests) {
        guard let files, let window = files.window else { return }
        let asked = next.focus != requests.focus, arrived = next.wantsFocus && !requests.wantsFocus
        requests.focus = next.focus; requests.wantsFocus = next.wantsFocus
        guard next.wantsFocus, asked || arrived, window.firstResponder !== files else { return }
        // Unless asked, leave the keyboard with a text field or the terminal.
        let current = window.firstResponder
        if asked || current == nil || current === window || current is FileTable || current is FileGridView { window.makeFirstResponder(files) }
    }
    /// A new view can't take the keyboard until it is in its window.
    func enteredWindow(_ current: ViewRequests) { requests.wantsFocus = false; requests.focus = current.focus; takeFocus(current) }

    // MARK: Keys

    /// True when the key was used.
    func key(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift]), chosen = chosen
        stopWaitingToRename()
        // A space while typing a name belongs to the name.
        let typing = typedAt.duration(to: .now) < .milliseconds(900)
        if flags.isSubset(of: [.shift, .option]), let letter = event.characters?.unicodeScalars.first, letter.value > 32, letter.value < 0xF700, letter.value != 127 { typedAt = .now }
        switch event.keyCode {
        case 49 where flags.isEmpty && typing: typedAt = .now; return false
        case 49 where flags.isEmpty: commands.preview(chosen)
        case 36 where flags.isEmpty, 76 where flags.isEmpty:
            if chosen.count > 1 { commands.rename(chosen) } else if let index = chosen.first.flatMap({ index(of: $0.url) }) { beginRename(index) }
        case 125 where flags == .command: commands.open(chosen)
        case 126 where flags == .command: commands.activate(); commands.tab.goUp()
        case 51 where flags == .command: commands.trash(chosen)
        case 51 where flags == [.command, .option]: commands.delete(chosen)
        case 53 where flags.isEmpty && !commands.tab.filter.isEmpty: commands.tab.filter = ""
        case 48 where flags.isEmpty && commands.workspace.dual: commands.workspace.switchPane()
        case 123 where flags.isEmpty: return step(-1)
        case 124 where flags.isEmpty: return step(1)
        default: return false
        }
        return true
    }

    private var typedAt = ContinuousClock.now - .seconds(10)
    private var typed = ""
    /// Typing the start of a name finds it. Tables do this by themselves.
    func typeSelect(_ event: NSEvent) -> Int? {
        guard let text = event.characters, let letter = text.unicodeScalars.first, letter.value >= 32, letter.value < 0xF700, letter.value != 127 else { return nil }
        if lastLetter.duration(to: .now) > .milliseconds(900) { typed = "" }
        lastLetter = .now; typed += text
        let names = listed.map(\.name)
        return names.firstIndex { $0.range(of: typed, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil }
            ?? names.firstIndex { $0.localizedStandardCompare(typed) == .orderedDescending }
    }
    private var lastLetter = ContinuousClock.now - .seconds(10)

    // MARK: Renaming in place

    private var renaming: (item: BrowserItem, editor: NameEditor)?
    var isRenaming: Bool { renaming != nil }
    private var chosenAt = ContinuousClock.now
    private var waitingToRename: DispatchWorkItem?

    /// Keeps only names whose files are still listed under the old one.
    func forgetTypedNames() { if !typedNames.isEmpty { typedNames = typedNames.filter { index(of: $0.key) != nil } } }
    func selectionMoved() { stopWaitingToRename(); chosenAt = .now }
    func stopWaitingToRename() { waitingToRename?.cancel(); waitingToRename = nil }
    /// A second, unhurried click on the name of the only selected file starts renaming, once it can't be a double-click.
    func clickedChosenName(_ index: Int) {
        guard renaming == nil, chosenAt.duration(to: .now) > .milliseconds(350) else { return }
        stopWaitingToRename()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.beginRename(index) } }
        waitingToRename = work
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: work)
    }
    func beginRename(_ index: Int) {
        guard renaming == nil, let item = item(index) else { return }
        if chosen != [item] { choose(index) }
        guard let editor = editor(at: index) else { commands.workspace.renameSingleItem(item); return }
        renaming = (item, editor)
        editor.beginEditing(item, delegate: self)
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.cancelOperation(_:)): finishRename(save: false)
        case #selector(NSResponder.insertNewline(_:)): finishRename(save: true)
        case #selector(NSResponder.insertTab(_:)): finishRename(save: true, then: 1)
        case #selector(NSResponder.insertBacktab(_:)): finishRename(save: true, then: -1)
        default: return false
        }
        return true
    }
    func controlTextDidEndEditing(_ notification: Notification) { finishRename(save: true) }
    /// `then` goes on to rename the file that many rows away, for working down a list.
    func finishRename(save: Bool, then step: Int = 0) {
        guard let (item, editor) = renaming else { return }
        let name = editor.typedName.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = step == 0 ? nil : index(of: item.url).flatMap { self.item($0 + step) }
        renaming = nil
        if editor.endEditing(), let files { files.window?.makeFirstResponder(files) }
        if save, !name.isEmpty, name != item.name {
            // Show the new name straight away. The old one comes back if the rename is refused.
            typedNames[item.url] = name
            let commands = commands
            Task {
                if !(await commands.workspace.rename(item, to: name)), typedNames.removeValue(forKey: item.url) != nil { redraw(item.url) }
            }
        }
        redraw(item.url)
        catchUp()
        if let next { commands.tab.select(paths: [next.url.path], renaming: true) }
    }

    // MARK: Menus and drags

    func menuNeedsUpdate(_ menu: NSMenu) {
        stopWaitingToRename()
        // Right-clicking a file outside the selection acts on that file and leaves the selection alone.
        let index = clicked, item = item(index), chosen = chosen
        let targets = item.map { item in chosen.contains { $0.url == item.url } ? chosen : [item] } ?? []
        commands.fill(menu, for: targets, rename: item == nil ? nil : { [weak self] in self?.beginRename(index) })
    }
    /// Files dropped on the Trash in the Dock.
    func dragEnded(_ session: NSDraggingSession, _ operation: NSDragOperation) {
        guard operation == .delete, let urls = session.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] else { return }
        let gone = Set(urls.map(\.path))
        commands.trash(listed.filter { gone.contains($0.url.path) })
    }
    static let outgoing: NSDragOperation = [.copy, .move, .link, .generic, .delete]
}

extension NSView {
    func snapshot() -> NSImage? {
        guard bounds.width > 0, bounds.height > 0, let pixels = bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        cacheDisplay(in: bounds, to: pixels)
        let image = NSImage(size: bounds.size); image.addRepresentation(pixels)
        return image
    }
}

/// A file's icon, or a small picture of what is inside it.
final class ArtView: NSView {
    private var icon: NSImage?
    private var thumbnail: Thumbnail?
    private var request: FileArt.Request?
    private var shown: (item: BrowserItem, points: CGFloat, thumbnails: Bool)?
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }

    func show(_ item: BrowserItem, points: CGFloat, thumbnails: Bool) {
        shown = (item, points, thumbnails)
        icon = FileArt.shared.icon(for: item)
        thumbnail = nil
        if thumbnails {
            thumbnail = FileArt.shared.thumbnail(for: item, points: points, scale: window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2, request: &request) { [weak self] image in
                guard let self, self.shown?.item.url == item.url else { return }
                self.thumbnail = image; self.needsDisplay = true
            }
        } else { request?.cancel(); request = nil }
        needsDisplay = true
    }
    func clear() { request?.cancel(); request = nil; icon = nil; thumbnail = nil; shown = nil }

    /// Where the picture itself is, inside the square it is given.
    var artFrame: NSRect {
        guard let size = thumbnail?.image.size, size.width > 0, size.height > 0 else { return bounds }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let fitted = NSSize(width: max(2, size.width * scale), height: max(2, size.height * scale))
        return NSRect(x: bounds.midX - fitted.width / 2, y: bounds.midY - fitted.height / 2, width: fitted.width, height: fitted.height)
    }
    override func draw(_ dirtyRect: NSRect) {
        let hints: [NSImageRep.HintKey: Any] = [.interpolation: NSImageInterpolation.high.rawValue]
        guard let thumbnail else { icon?.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: hints); return }
        let rect = artFrame, dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let radius = min(6, max(1.5, bounds.width * 0.06)), shape = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        if let backing = thumbnail.backing(darkWindow: dark) { backing.setFill(); shape.fill() }
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        thumbnail.image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: hints)
        NSGraphicsContext.restoreGraphicsState()
        // Keeps a white screenshot from melting into a light window, and a dark one into a dark window.
        if thumbnail.tone == .opaque {
            (dark ? NSColor.white : .black).withAlphaComponent(0.16).setStroke()
            let edge = NSBezierPath(roundedRect: rect.insetBy(dx: 0.25, dy: 0.25), xRadius: radius, yRadius: radius); edge.lineWidth = 0.5; edge.stroke()
        }
    }
}

extension GitMark {
    /// Readable on both light and dark windows. Always shown with a letter, so color is never the only clue.
    var color: NSColor? {
        func pair(_ light: UInt32, _ dark: UInt32) -> NSColor {
            NSColor(name: nil) { appearance in
                let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
                return NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
            }
        }
        switch self {
        case .modified: return pair(0x8A5A00, 0xE8C07A)
        case .added, .untracked: return pair(0x17702F, 0x7FD298)
        case .renamed: return pair(0x0B5EA8, 0x86BDF0)
        case .conflict: return pair(0xB3261E, 0xF28B82)
        case .inside, .ignored: return nil
        }
    }
}

/// Tag dots, Git state, link and cloud marks, and Column View's chevron, set against the right edge.
final class BadgeView: NSView {
    struct Content: Equatable {
        var tags: [FileTags.Color] = []
        var mark: GitMark?
        var link = false, broken = false, cloud = false, chevron = false
    }
    private var content = Content()
    private var zoom: CGFloat = 1
    var emphasized = false { didSet { if emphasized != oldValue { needsDisplay = true } } }
    /// Sits on top of a picture, so it brings its own background.
    var capsule = false
    private(set) var width: CGFloat = 0

    func show(_ next: Content, zoom: CGFloat) {
        guard next != content || zoom != self.zoom else { return }
        content = next; self.zoom = zoom
        width = parts.reduce(0) { $0 + $1.width } + (parts.isEmpty ? 0 : (capsule ? 4 : 2) * zoom)
        isHidden = parts.isEmpty; needsDisplay = true
    }
    private enum Part { case tags([FileTags.Color]), mark(GitMark), symbol(String, CGFloat) }
    private var parts: [(part: Part, width: CGFloat)] {
        var parts: [(Part, CGFloat)] = []
        if !content.tags.isEmpty { let shown = Array(content.tags.prefix(4)); parts.append((.tags(shown), (CGFloat(shown.count - 1) * 5 + 13) * zoom)) }
        if content.cloud { parts.append((.symbol("icloud.and.arrow.down", 10), 18 * zoom)) }
        if content.broken { parts.append((.symbol("questionmark.circle", 10), 15 * zoom)) } else if content.link { parts.append((.symbol("arrow.up.right", 8), 13 * zoom)) }
        if let mark = content.mark, !mark.letter.isEmpty { parts.append((.mark(mark), 15 * zoom)) }
        if content.chevron { parts.append((.symbol("chevron.right", 8.5), 12 * zoom)) }
        return parts
    }
    override func draw(_ dirtyRect: NSRect) {
        var x = bounds.width - width
        if capsule {
            let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: bounds.height / 2, yRadius: bounds.height / 2)
            NSColor.windowBackgroundColor.withAlphaComponent(0.92).setFill(); shape.fill()
            NSColor.separatorColor.setStroke(); shape.stroke()
            x += 2 * zoom
        }
        for (part, width) in parts {
            switch part {
            case .tags(let colors):
                let side = 8 * zoom
                for (index, color) in colors.enumerated().reversed() {
                    let dot = NSBezierPath(ovalIn: NSRect(x: x + 2 * zoom + CGFloat(index) * 5 * zoom, y: bounds.midY - side / 2, width: side, height: side))
                    color.nsColor.setFill(); dot.fill()
                    (emphasized ? NSColor.white : NSColor.windowBackgroundColor).withAlphaComponent(0.9).setStroke(); dot.lineWidth = 1; dot.stroke()
                }
            case .mark(let mark):
                let color = emphasized ? NSColor.alternateSelectedControlTextColor : mark.color ?? GitMark.modified.color!
                let size = (mark == .inside ? 7 : 10.5) * zoom
                let text = NSAttributedString(string: mark.letter, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: color])
                let bounds = text.size()
                text.draw(at: NSPoint(x: x + (width - bounds.width) / 2, y: self.bounds.midY - bounds.height / 2))
            case .symbol(let name, let size):
                let color = emphasized ? NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.85) : name == "questionmark.circle" ? .systemOrange : .secondaryLabelColor
                if let image = Self.symbol(name, size * zoom, color) {
                    image.draw(in: NSRect(x: x + (width - image.size.width) / 2, y: bounds.midY - image.size.height / 2, width: image.size.width, height: image.size.height))
                }
            }
            x += width
        }
    }
    private static func symbol(_ name: String, _ size: CGFloat, _ color: NSColor) -> NSImage? {
        // Settled here, where the window's own light or dark look applies. The image would pick the system's.
        let color = NSColor(cgColor: color.cgColor) ?? color
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .semibold).applying(.init(paletteColors: [color])))
    }
}
