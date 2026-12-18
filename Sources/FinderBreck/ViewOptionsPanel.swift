import SwiftUI
import AppKit

/// Opens View Options for its pane. ⌘J opens the active pane's.
struct ViewOptionsButton: View {
    let workspace: Workspace
    let tab: BrowserTab
    let active: Bool
    var body: some View {
        Button { workspace.activate(tab); workspace.showingViewOptions.toggle() } label: {
            Image(systemName: "textformat.size")
                .font(.ui(11.5, weight: .medium))
                .frame(width: zoomed(30), height: zoomed(24))
                .skeuoRaised(cornerRadius: 6)
        }
        .buttonStyle(.press)
        .help("View options: text size, font, icons and columns (⌘J)")
        .accessibilityLabel("View options")
        .popover(isPresented: Binding(get: { active && workspace.showingViewOptions }, set: { if !$0 { workspace.showingViewOptions = false } }), arrowEdge: .bottom) {
            ViewOptionsPanel(workspace: workspace, tab: tab)
        }
    }
}

/// Makes the files in this view bigger or smaller.
struct ItemSizeSlider: View {
    let mode: BrowserViewMode
    var body: some View {
        let options = ViewOptions.shared
        Slider(value: Binding(get: { options.itemSize(for: mode) }, set: { options.setItemSize($0.rounded(), for: mode) }), in: ViewOptions.sizeRange(for: mode))
            .controlSize(.mini)
            .help(mode == .icons ? "Icon size" : "Text and icon size")
            .accessibilityLabel(mode == .icons ? "Icon size" : "Text and icon size")
    }
}

/// The panel keeps one size while everything around it changes, so the control under the pointer stays put.
private struct ViewOptionsPanel: View {
    let workspace: Workspace
    @Bindable var tab: BrowserTab

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                section("Everything") { InterfaceOptions().labeledContentStyle(OptionRow()) }
                section(title) { ItemOptions(mode: tab.viewMode).labeledContentStyle(OptionRow()) }
                if tab.viewMode == .list { section("Columns") { ColumnOptions() } }
                section("Files") { FileOptions() }
                Divider()
                Toggle(isOn: $tab.remembersFolderView) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Always open “\(tab.url.displayName)” this way").lineLimit(1).truncationMode(.middle)
                        Text("Keeps its view, sorting and hidden files apart from other folders.").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .toggleStyle(.checkbox)
            .padding(16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .font(.system(size: 13))
        .controlSize(.regular)
        .frame(width: 334)
        .frame(maxHeight: 640)
        .fixedSize(horizontal: false, vertical: true)
    }
    private var title: String {
        switch tab.viewMode {
        case .icons: return "Icon View"
        case .list: return "List View"
        case .columns: return "Column View"
        }
    }
    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            content()
        }
    }
}
/// Labels share a width, so the controls line up. A checkbox is drawn with this style too, so those go back to their own.
private struct OptionRow: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label.lineLimit(1).fixedSize().frame(width: 52, alignment: .leading)
            configuration.content
        }
    }
}

// MARK: - Groups shared with Settings

/// Zoom and font, for the whole interface.
struct InterfaceOptions: View {
    @Bindable private var options = ViewOptions.shared
    var body: some View {
        LabeledContent("Zoom") {
            HStack(spacing: 4) {
                Button { options.zoomOut() } label: { Image(systemName: "minus").frame(width: 14, height: 14) }.disabled(options.zoom <= ViewOptions.zoomSteps.first!).help("Smaller (⌘−)").accessibilityLabel("Smaller")
                Button { options.zoom = 1 } label: { Text(options.zoomLabel).monospacedDigit().frame(width: 42) }.help("Back to 100% (⌘0)")
                Button { options.zoomIn() } label: { Image(systemName: "plus").frame(width: 14, height: 14) }.disabled(options.zoom >= ViewOptions.zoomSteps.last!).help("Bigger (⌘+)").accessibilityLabel("Bigger")
            }
        }
        LabeledContent("Font") { FontPicker(family: $options.fontFamily).frame(width: 190) }
    }
}

/// Sizes and spacing for one view.
struct ItemOptions: View {
    let mode: BrowserViewMode
    @Bindable private var options = ViewOptions.shared
    var body: some View {
        switch mode {
        case .icons:
            size("Icons", $options.grid.icon, GridStyle.iconRange)
            size("Text", $options.grid.text, GridStyle.textRange)
            Toggle("Dimensions or size under the name", isOn: $options.grid.showsDetails).labeledContentStyle(.automatic)
        case .list:
            rows($options.list)
            Toggle("Alternating row colors", isOn: $options.alternatingRows).labeledContentStyle(.automatic)
        case .columns:
            rows($options.columns)
        }
        if !options.isDefault(for: mode) { Button("Reset \(mode.rawValue)") { options.reset(mode) }.controlSize(.small) }
    }
    @ViewBuilder private func rows(_ style: Binding<RowStyle>) -> some View {
        size("Text", style.text, RowStyle.textRange)
        size("Icons", style.icon, RowStyle.iconRange)
        LabeledContent("Spacing") {
            Picker("Spacing", selection: style.spacing) { ForEach(RowSpacing.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
        }
    }
    private func size(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0.rounded() }), in: range) { Text(title) }.labelsHidden().frame(width: 150)
                Text("\(Int(value.wrappedValue))").monospacedDigit().foregroundStyle(.secondary).frame(width: 28, alignment: .trailing)
            }
        }
    }
}

struct ColumnOptions: View {
    var body: some View {
        let options = ViewOptions.shared
        LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(ListColumnID.alphabetical) { column in
                Toggle(column.menuTitle, isOn: Binding(get: { options.listColumns.contains(column) }, set: { _ in options.toggleListColumn(column) }))
            }
        }
        if options.listColumns != ListColumnID.defaults || !options.listColumnWidths.isEmpty { Button("Reset Columns") { options.resetListColumns() }.controlSize(.small) }
    }
}

struct FileOptions: View {
    @Bindable private var options = ViewOptions.shared
    var body: some View {
        Toggle("Show what’s inside images, video and PDFs", isOn: $options.thumbnails)
        Toggle("Say “Today” and “Yesterday”", isOn: $options.relativeDates)
        Toggle("Color names by Git status", isOn: $options.gitColors)
    }
}

/// Installed fonts in a native menu, filled when it opens: there can be hundreds.
private struct FontPicker: NSViewRepresentable {
    @Binding var family: String
    private static let system = "System Font"

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton()
        button.target = context.coordinator; button.action = #selector(Coordinator.choose(_:))
        button.menu?.delegate = context.coordinator
        button.setContentHuggingPriority(.defaultLow, for: .horizontal); button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.setAccessibilityLabel("Font")
        return button
    }
    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        let title = family.isEmpty ? Self.system : family
        if button.itemTitles.isEmpty { button.addItem(withTitle: title) }
        else if button.item(withTitle: title) == nil { button.removeAllItems(); button.addItem(withTitle: title) }
        button.selectItem(withTitle: title)
    }
    @MainActor final class Coordinator: NSObject, NSMenuDelegate {
        var parent: FontPicker
        init(_ parent: FontPicker) { self.parent = parent }
        @objc func choose(_ button: NSPopUpButton) { parent.family = button.titleOfSelectedItem == FontPicker.system ? "" : button.titleOfSelectedItem ?? "" }
        func menuNeedsUpdate(_ menu: NSMenu) {
            let current = parent.family.isEmpty ? FontPicker.system : parent.family
            menu.removeAllItems()
            for name in [FontPicker.system] + ViewOptions.systemDesigns.map(\.name) { menu.addItem(withTitle: name, action: nil, keyEquivalent: "") }
            menu.addItem(.separator())
            for name in NSFontManager.shared.availableFontFamilies where !name.hasPrefix(".") { menu.addItem(withTitle: name, action: nil, keyEquivalent: "") }
            if let item = menu.item(withTitle: current) { item.state = .on }
        }
    }
}
