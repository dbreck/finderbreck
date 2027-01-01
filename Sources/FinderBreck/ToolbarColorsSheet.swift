import SwiftUI
import AppKit

/// Reusable editor for per-button toolbar colors, used both inside Settings -> Toolbar
/// and in the standalone Toolbar Button Colors sheet.
struct ToolbarColorsEditorContent: View {
    @Bindable private var theme = AppTheme.shared
    @Environment(\.colorScheme) private var scheme
    var compact: Bool = false

    private var grouped: [(group: ToolbarButtonDescriptor.Group, items: [ToolbarButtonDescriptor])] {
        ToolbarButtonDescriptor.grouped()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            previewStrip
            controlsRow
            Divider().opacity(0.5)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(grouped, id: \.group) { section in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(section.group.rawValue.uppercased())
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .tracking(0.6)
                                .padding(.horizontal, 4)

                            VStack(spacing: 0) {
                                ForEach(Array(section.items.enumerated()), id: \.element.id) { index, item in
                                    ToolbarButtonColorRow(descriptor: item)
                                    if index < section.items.count - 1 {
                                        Divider().opacity(0.35).padding(.leading, 40)
                                    }
                                }
                            }
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.primary.opacity(scheme == .dark ? 0.05 : 0.035))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                            )
                        }
                    }
                }
                .padding(.vertical, 2)
                .padding(.trailing, 4)
            }
        }
    }

    /// Live miniature preview of the main toolbar buttons with their current colors and style.
    private var previewStrip: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("LIVE TOOLBAR PREVIEW")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .tracking(0.6)
                Spacer()
                let customCount = theme.toolbarButtonColors.count
                Text(customCount == 0 ? "Default monochrome" : "\(customCount) custom \(customCount == 1 ? "button" : "buttons")")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 5) {
                    ForEach(ToolbarButtonDescriptor.all.filter { $0.group != .optional }) { item in
                        ToolbarButtonPreviewBadge(
                            symbol: item.symbol,
                            colorHex: theme.toolbarButtonColors[item.id],
                            style: theme.toolbarColorStyle,
                            size: CGSize(width: 26, height: 22)
                        )
                        .help(item.title)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .scrollIndicators(.hidden)
            .skeuoRecessed(cornerRadius: 8)
        }
    }

    private var controlsRow: some View {
        HStack(spacing: 10) {
            Picker("Style", selection: $theme.toolbarColorStyle) {
                ForEach(ToolbarColorStyle.allCases) { style in
                    Text(style.rawValue).tag(style)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 220)

            Spacer(minLength: 8)

            Button("Color-Coded") {
                theme.applyToolbarPreset(ToolbarColorPalette.colorCoded)
            }
            .controlSize(.small)
            .buttonStyle(.bordered)
            .help("Assign distinct colors to every toolbar button")

            Button("By Role") {
                theme.applyToolbarPreset(ToolbarColorPalette.byRole)
            }
            .controlSize(.small)
            .buttonStyle(.bordered)
            .help("Color-code buttons by category")

            Button("Reset All") {
                theme.resetToolbarColors()
            }
            .controlSize(.small)
            .buttonStyle(.bordered)
            .disabled(theme.toolbarButtonColors.isEmpty)
            .help("Restore all toolbar buttons to default macOS colors")
        }
    }
}

private struct ToolbarButtonPreviewBadge: View {
    let symbol: String
    let colorHex: String?
    let style: ToolbarColorStyle
    var size: CGSize = CGSize(width: 28, height: 24)
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let color = colorHex.flatMap(Color.init(hex:))
        let nsColor = colorHex.flatMap(NSColor.init(hexString:))
        let isTinted = style == .tinted && color != nil

        ZStack {
            if isTinted, let color {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(color)
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.75)
                    }
            } else {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(scheme == .dark ? 0.11 : 0.08))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                    }
            }

            let iconColor: Color = {
                guard let color else { return .primary }
                if isTinted {
                    if let nsColor {
                        return AppTheme.contrastWithWhite(nsColor) >= 3.2 ? .white : .black
                    }
                    return .white
                }
                return color
            }()

            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(iconColor)
        }
        .frame(width: size.width, height: size.height)
    }
}

private struct ToolbarButtonColorRow: View {
    let descriptor: ToolbarButtonDescriptor
    @Bindable private var theme = AppTheme.shared

    private var currentHex: String {
        theme.toolbarButtonColors[descriptor.id] ?? ""
    }

    private var isCustomColor: Bool {
        !currentHex.isEmpty && !ToolbarColorPalette.swatches.contains {
            $0.hex.caseInsensitiveCompare(currentHex) == .orderedSame
        }
    }

    private var customPickerBinding: Binding<Color> {
        Binding(
            get: { Color(hex: currentHex) ?? AppTheme.shared.accentColor },
            set: { newColor in
                if let hex = newColor.hexString {
                    theme.setToolbarColor(hex, for: descriptor.id)
                }
            }
        )
    }

    var body: some View {
        HStack(spacing: 10) {
            ToolbarButtonPreviewBadge(
                symbol: descriptor.symbol,
                colorHex: currentHex.isEmpty ? nil : currentHex,
                style: theme.toolbarColorStyle
            )

            Text(descriptor.title)
                .font(.system(size: 12.5, weight: .medium))
                .frame(width: 108, alignment: .leading)
                .lineLimit(1)

            Spacer(minLength: 6)

            HStack(spacing: 5) {
                ForEach(ToolbarColorPalette.swatches, id: \.name) { swatch in
                    let selected = swatch.hex.isEmpty
                        ? currentHex.isEmpty
                        : currentHex.caseInsensitiveCompare(swatch.hex) == .orderedSame
                    Button {
                        theme.setToolbarColor(swatch.hex.isEmpty ? nil : swatch.hex, for: descriptor.id)
                    } label: {
                        ZStack {
                            if swatch.hex.isEmpty {
                                Circle()
                                    .fill(Color.primary.opacity(0.14))
                                    .overlay(
                                        Image(systemName: "slash.circle")
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(.secondary)
                                    )
                            } else {
                                Circle()
                                    .fill(Color(hex: swatch.hex) ?? .accentColor)
                            }
                            if selected {
                                Circle()
                                    .strokeBorder(.white, lineWidth: 2)
                                    .padding(1.5)
                                Circle()
                                    .strokeBorder(Color.black.opacity(0.35), lineWidth: 0.75)
                            }
                        }
                        .frame(width: 17, height: 17)
                    }
                    .buttonStyle(.plain)
                    .help("\(descriptor.title): \(swatch.name)")
                    .accessibilityLabel("\(descriptor.title) \(swatch.name)")
                }

                ColorPicker("", selection: customPickerBinding, supportsOpacity: false)
                    .labelsHidden()
                    .fixedSize()
                    .padding(.leading, 4)
                    .overlay {
                        if isCustomColor {
                            RoundedRectangle(cornerRadius: 5)
                                .strokeBorder(AppTheme.shared.accentColor, lineWidth: 1.5)
                                .padding(.leading, 4)
                                .allowsHitTesting(false)
                        }
                    }
                    .help("Pick any custom color for \(descriptor.title)")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }
}

struct ToolbarColorsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Toolbar Button Colors", systemImage: "paintpalette")
                        .font(.title2.bold())
                    Text("Pick a color for each toolbar button so key actions stand out at a glance. Changes apply live.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            ToolbarColorsEditorContent()

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 620, height: 560)
    }
}
