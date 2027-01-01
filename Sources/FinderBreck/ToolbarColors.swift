import SwiftUI
import AppKit

/// How custom toolbar button colors are rendered on the window toolbar.
enum ToolbarColorStyle: String, CaseIterable, Codable, Identifiable {
    case icon = "Icon Color"
    case tinted = "Colored Button"

    var id: String { rawValue }
}

/// Static catalog entry for every customizable toolbar item in `BrowserWindow`.
struct ToolbarButtonDescriptor: Identifiable, Hashable {
    enum Group: String, CaseIterable, Identifiable {
        case navigation = "Navigation"
        case actions = "Actions"
        case utilities = "Utilities"
        case conversion = "Conversion"
        case optional = "More (Customize Toolbar)"

        var id: String { rawValue }
    }

    let id: String
    let title: String
    let symbol: String
    let group: Group

    static let all: [ToolbarButtonDescriptor] = [
        // Navigation
        ToolbarButtonDescriptor(id: "back", title: "Back", symbol: "chevron.left", group: .navigation),
        ToolbarButtonDescriptor(id: "forward", title: "Forward", symbol: "chevron.right", group: .navigation),
        ToolbarButtonDescriptor(id: "view", title: "View", symbol: "rectangle.split.3x1", group: .navigation),
        // Actions
        ToolbarButtonDescriptor(id: "dual-pane", title: "Dual Pane", symbol: "rectangle.split.2x1", group: .actions),
        ToolbarButtonDescriptor(id: "new-folder", title: "New Folder", symbol: "folder.badge.plus", group: .actions),
        ToolbarButtonDescriptor(id: "copy-path", title: "Path", symbol: "link", group: .actions),
        ToolbarButtonDescriptor(id: "quick-look", title: "Quick Look", symbol: "eye", group: .actions),
        ToolbarButtonDescriptor(id: "trash-delete", title: "Trash", symbol: "trash", group: .actions),
        ToolbarButtonDescriptor(id: "file-actions", title: "Actions", symbol: "ellipsis.circle", group: .actions),
        // Utilities
        ToolbarButtonDescriptor(id: "find", title: "Find", symbol: "magnifyingglass", group: .utilities),
        ToolbarButtonDescriptor(id: "terminal-shelf", title: "Terminal", symbol: "terminal", group: .utilities),
        ToolbarButtonDescriptor(id: "tab-sets", title: "Tab Sets", symbol: "rectangle.stack", group: .utilities),
        ToolbarButtonDescriptor(id: "compare", title: "Sync / Compare", symbol: "arrow.left.arrow.right", group: .utilities),
        ToolbarButtonDescriptor(id: "tools", title: "Tools", symbol: "wrench.and.screwdriver", group: .utilities),
        ToolbarButtonDescriptor(id: "inspector", title: "Inspector", symbol: "sidebar.right", group: .utilities),
        // Conversion
        ToolbarButtonDescriptor(id: "convert-image", title: "Convert Image", symbol: "photo.on.rectangle", group: .conversion),
        ToolbarButtonDescriptor(id: "convert-video", title: "Convert Video", symbol: "film", group: .conversion),
        // Optional (hidden by default in Customize Toolbar)
        ToolbarButtonDescriptor(id: "view-options", title: "View Options", symbol: "slider.horizontal.3", group: .optional),
        ToolbarButtonDescriptor(id: "queue", title: "Transfer Queue", symbol: "list.bullet.rectangle", group: .optional),
        ToolbarButtonDescriptor(id: "compress", title: "Compress", symbol: "archivebox", group: .optional),
        ToolbarButtonDescriptor(id: "size-browser", title: "Folder Size", symbol: "chart.bar", group: .optional),
        ToolbarButtonDescriptor(id: "invisibles", title: "Show Invisibles", symbol: "eye.slash", group: .optional),
        ToolbarButtonDescriptor(id: "palette", title: "Jump (⌘K)", symbol: "command", group: .optional)
    ]

    static func grouped() -> [(group: Group, items: [ToolbarButtonDescriptor])] {
        Group.allCases.compactMap { group in
            let items = all.filter { $0.group == group }
            return items.isEmpty ? nil : (group, items)
        }
    }
}

/// Curated swatches and one-click starter palettes for toolbar buttons.
enum ToolbarColorPalette {
    static let swatches: [(name: String, hex: String)] = [
        ("Default", ""),
        ("Magenta", "#E63080"),
        ("Crimson", "#EF4444"),
        ("Coral", "#F97316"),
        ("Amber", "#F59E0B"),
        ("Emerald", "#10B981"),
        ("Teal", "#14B8A6"),
        ("Cyan", "#06B6D4"),
        ("Blue", "#3B82F6"),
        ("Indigo", "#6366F1"),
        ("Violet", "#8B5CF6"),
        ("Slate", "#94A3B8")
    ]

    /// Semantic palette where each button stands out clearly from its neighbors.
    static let colorCoded: [String: String] = [
        "back": "#06B6D4",
        "forward": "#06B6D4",
        "view": "#6366F1",
        "dual-pane": "#8B5CF6",
        "new-folder": "#10B981",
        "copy-path": "#06B6D4",
        "quick-look": "#3B82F6",
        "trash-delete": "#EF4444",
        "file-actions": "#F59E0B",
        "find": "#F59E0B",
        "terminal-shelf": "#10B981",
        "tab-sets": "#8B5CF6",
        "compare": "#14B8A6",
        "tools": "#F97316",
        "inspector": "#3B82F6",
        "convert-image": "#E63080",
        "convert-video": "#F97316",
        "view-options": "#6366F1",
        "queue": "#06B6D4",
        "compress": "#F59E0B",
        "size-browser": "#E63080",
        "invisibles": "#94A3B8",
        "palette": "#E63080"
    ]

    /// Grouped by role so related buttons share a visual family.
    static let byRole: [String: String] = [
        "back": "#3B82F6",
        "forward": "#3B82F6",
        "view": "#3B82F6",
        "dual-pane": "#6366F1",
        "new-folder": "#10B981",
        "copy-path": "#14B8A6",
        "quick-look": "#06B6D4",
        "trash-delete": "#EF4444",
        "file-actions": "#94A3B8",
        "find": "#F59E0B",
        "terminal-shelf": "#10B981",
        "tab-sets": "#8B5CF6",
        "compare": "#14B8A6",
        "tools": "#F59E0B",
        "inspector": "#6366F1",
        "convert-image": "#E63080",
        "convert-video": "#E63080",
        "view-options": "#6366F1",
        "queue": "#06B6D4",
        "compress": "#F59E0B",
        "size-browser": "#F97316",
        "invisibles": "#94A3B8",
        "palette": "#8B5CF6"
    ]
}

extension NSColor {
    convenience init?(hexString: String) {
        let cleaned = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }
}

/// Reusable icon view for toolbar items that renders either the standard monochrome glyph,
/// a colored icon glyph, or a high-contrast colored pill badge without changing view identity.
struct ToolbarItemGlyph: View {
    let id: String
    let symbol: String
    @Bindable private var theme = AppTheme.shared
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let customColor = theme.toolbarColor(for: id)
        let customNSColor = theme.toolbarNSColor(for: id)
        let isPill = customColor != nil && theme.toolbarColorStyle == .tinted
        let iconColor: Color = {
            guard let customColor else { return .primary }
            if isPill {
                if let ns = customNSColor {
                    return AppTheme.contrastWithWhite(ns) >= 3.2 ? .white : .black
                }
                return .white
            }
            return customColor
        }()

        Image(systemName: symbol)
            .font(isPill ? .system(size: 11.5, weight: .semibold) : nil)
            .symbolRenderingMode(customColor != nil ? .palette : .monochrome)
            .foregroundStyle(iconColor)
            .frame(width: isPill ? 26 : nil, height: isPill ? 20 : nil)
            .background {
                if isPill, let customColor {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [customColor, customColor.opacity(0.82)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.75)
                        }
                }
            }
            .opacity(isEnabled ? 1.0 : 0.42)
    }
}

/// Reusable SwiftUI label for toolbar items that applies the user's chosen color
/// without changing `ToolbarItem` view identity.
struct ToolbarItemLabel: View {
    let id: String
    let title: String
    let symbol: String
    var showTitleAndIcon: Bool = false

    var body: some View {
        if showTitleAndIcon {
            Label {
                Text(title)
            } icon: {
                ToolbarItemGlyph(id: id, symbol: symbol)
            }
            .labelStyle(.titleAndIcon)
        } else {
            Label {
                Text(title)
            } icon: {
                ToolbarItemGlyph(id: id, symbol: symbol)
            }
        }
    }
}

/// Color-aware split toolbar control (primary click + native AppKit dropdown menu) that
/// avoids AppKit `NSSegmentedControl`'s forced monochrome template masking while preserving
/// primary-click behavior, live menu checkmark updates, and constant view identity.
struct ToolbarSplitMenuButton: View {
    let id: String
    let title: String
    let symbol: String
    let primaryAction: () -> Void
    let populateMenu: @MainActor (NSMenu) -> Void

    var body: some View {
        HStack(spacing: 1) {
            Button(action: primaryAction) {
                Label {
                    Text(title)
                } icon: {
                    ToolbarItemGlyph(id: id, symbol: symbol)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)

            ToolbarChevronPopUp(title: "\(title) Options", populateMenu: populateMenu)
                .frame(width: 14, height: 20)
        }
        .padding(.horizontal, 4)
    }
}

/// Borderless native `NSPopUpButton` chevron whose `NSMenu` updates dynamically via `menuNeedsUpdate`.
private struct ToolbarChevronPopUp: NSViewRepresentable {
    let title: String
    let populateMenu: @MainActor (NSMenu) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(populateMenu: populateMenu)
    }

    func makeNSView(context: Context) -> NSPopUpButton {
        let popUp = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 14, height: 20), pullsDown: true)
        popUp.isBordered = false
        popUp.bezelStyle = .regularSquare
        popUp.imagePosition = .imageOnly
        if let cell = popUp.cell as? NSPopUpButtonCell {
            cell.arrowPosition = .noArrow
        }
        popUp.setAccessibilityLabel(title)

        let menu = NSMenu(title: title)
        menu.autoenablesItems = false
        menu.delegate = context.coordinator
        popUp.menu = menu
        context.coordinator.refresh(menu)
        return popUp
    }

    func updateNSView(_ popUp: NSPopUpButton, context: Context) {
        context.coordinator.populateMenu = populateMenu
        if let menu = popUp.menu {
            context.coordinator.refresh(menu)
        }
    }

    @MainActor final class Coordinator: NSObject, NSMenuDelegate {
        var populateMenu: @MainActor (NSMenu) -> Void

        init(populateMenu: @escaping @MainActor (NSMenu) -> Void) {
            self.populateMenu = populateMenu
        }

        func refresh(_ menu: NSMenu) {
            menu.removeAllItems()
            // Pull-down NSPopUpButton uses item 0 as the button's displayed icon.
            let anchor = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            let cfg = NSImage.SymbolConfiguration(pointSize: 9, weight: .bold)
            anchor.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg)
            menu.addItem(anchor)
            populateMenu(menu)
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            refresh(menu)
        }
    }
}
