import SwiftUI
import AppKit

/// Computes the macOS Finder-style editable selection range for renaming a file or folder.
enum RenameSelection {
    /// Selects just the filename stem before the final extension for regular files.
    /// Directories, dotfiles without a second extension (e.g. `.env`), and extensionless files select the full name.
    static func range(for name: String, isDirectory: Bool) -> NSRange {
        let nsName = name as NSString
        let fullLength = nsName.length
        guard !isDirectory, fullLength > 0 else {
            return NSRange(location: 0, length: fullLength)
        }
        let dotRange = nsName.range(of: ".", options: .backwards)
        if dotRange.location != NSNotFound && dotRange.location > 0 && dotRange.location < fullLength - 1 {
            return NSRange(location: 0, length: dotRange.location)
        }
        return NSRange(location: 0, length: fullLength)
    }
}

/// Native AppKit inline rename text field that immediately focuses and highlights the stem before the extension.
struct InlineRenameField: NSViewRepresentable {
    let initialName: String
    let isDirectory: Bool
    var alignment: NSTextAlignment = .left
    var fontSize: CGFloat = 12.5
    let onCommit: (String) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: initialName)
        field.font = .systemFont(ofSize: fontSize)
        field.alignment = alignment
        field.isBordered = true
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.focusRingType = .default
        field.drawsBackground = true
        field.backgroundColor = .textBackgroundColor
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.delegate = context.coordinator
        context.coordinator.field = field
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        if !context.coordinator.didFocus {
            context.coordinator.didFocus = true
            DispatchQueue.main.async {
                guard let window = nsView.window else { return }
                window.makeFirstResponder(nsView)
                if let editor = nsView.currentEditor() {
                    editor.selectedRange = RenameSelection.range(for: initialName, isDirectory: isDirectory)
                }
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: InlineRenameField
        weak var field: NSTextField?
        var didFocus = false
        private var finished = false

        init(_ parent: InlineRenameField) { self.parent = parent }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                finish(commit: false)
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                finish(commit: true)
                return true
            }
            return false
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            finish(commit: true)
        }

        private func finish(commit: Bool) {
            guard !finished else { return }
            finished = true
            if commit, let raw = field?.stringValue {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty && trimmed != parent.initialName {
                    parent.onCommit(trimmed)
                    return
                }
            }
            parent.onCancel()
        }
    }
}
