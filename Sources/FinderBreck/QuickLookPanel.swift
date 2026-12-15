import SwiftUI
import AppKit
import Quartz

/// Resizable floating Quick Look window for inspecting images, PDFs, media, and code.
@MainActor
final class QuickLookWindowController: NSObject, NSWindowDelegate {
    static let shared = QuickLookWindowController()

    private var panel: QuickLookPanel?
    private var currentURL: URL?
    private var currentRevision: String = ""
    private var onClose: (() -> Void)?

    func show(url: URL, revision: String, onClose: @escaping () -> Void) {
        self.currentURL = url
        self.currentRevision = revision
        self.onClose = onClose

        let rootView = QuickLookWindowContent(
            url: url,
            revision: revision,
            onOpen: { [weak self] in
                NSWorkspace.shared.open(url)
                self?.close()
            },
            onReveal: {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            },
            onClose: { [weak self] in
                self?.close()
            }
        )

        if let panel {
            panel.title = url.lastPathComponent
            panel.contentViewController = NSHostingController(rootView: rootView)
            if !panel.isVisible {
                panel.makeKeyAndOrderFront(nil)
            } else {
                panel.orderFront(nil)
            }
            return
        }

        let newPanel = QuickLookPanel(
            contentRect: NSRect(x: 0, y: 0, width: 860, height: 640),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        newPanel.title = url.lastPathComponent
        newPanel.minSize = NSSize(width: 440, height: 320)
        newPanel.isReleasedWhenClosed = false
        newPanel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        newPanel.delegate = self
        newPanel.onDismissKey = { [weak self] in self?.close() }
        newPanel.contentViewController = NSHostingController(rootView: rootView)
        if !newPanel.setFrameUsingName("FinderBreckQuickLookWindow") {
            newPanel.center()
        }
        newPanel.setFrameAutosaveName("FinderBreckQuickLookWindow")
        newPanel.makeKeyAndOrderFront(nil)
        self.panel = newPanel
    }

    func updateIfVisible(url: URL?, revision: String) {
        guard let panel, panel.isVisible else { return }
        guard let url else {
            close()
            return
        }
        if currentURL != url || currentRevision != revision {
            show(url: url, revision: revision, onClose: onClose ?? {})
        }
    }

    func close() {
        panel?.orderOut(nil)
        currentURL = nil
        let callback = onClose
        onClose = nil
        callback?()
    }

    func windowWillClose(_ notification: Notification) {
        currentURL = nil
        let callback = onClose
        onClose = nil
        callback?()
    }
}

/// NSPanel subclass that dismisses on Space or Escape like macOS Finder Quick Look.
@MainActor
private final class QuickLookPanel: NSPanel {
    var onDismissKey: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 || event.keyCode == 53 { // Space or Escape
            onDismissKey?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onDismissKey?()
    }
}

private struct QuickLookWindowContent: View {
    let url: URL
    let revision: String
    let onOpen: () -> Void
    let onReveal: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            QuickPreview(url: url, revision: revision)
                .frame(minWidth: 420, maxWidth: .infinity, minHeight: 280, maxHeight: .infinity)
                .background(Color.black.opacity(0.08))

            Divider()

            HStack(spacing: 10) {
                Text(url.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("Reveal in Finder", action: onReveal)
                Button("Open", action: onOpen)
                Button("Done", action: onClose)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.bar)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
