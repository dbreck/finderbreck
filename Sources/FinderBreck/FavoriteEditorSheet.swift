import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct FavoriteEditorSheet: View {
    let store: FavoritesStore
    let initial: SidebarNode
    let initialGroupID: UUID?
    let isNew: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    enum IconSourceTab: Int, CaseIterable, Identifiable {
        case noneOrAuto = 0
        case symbol = 1
        case emoji = 2
        case image = 3
        var id: Int { rawValue }
    }

    @State private var name: String
    @State private var path: String
    @State private var isGroup: Bool
    @State private var iconTab: IconSourceTab
    @State private var symbolName: String
    @State private var symbolStyle: SidebarIconCatalog.SymbolStyle
    @State private var symbolCategory: SidebarIconCatalog.SymbolCategory = .all
    @State private var symbolSearch: String = ""
    @State private var emojiText: String
    @State private var emojiCategory: SidebarIconCatalog.EmojiCategory = .all
    @State private var emojiSearch: String = ""
    @State private var imagePath: String
    @State private var imageDropTargeted: Bool = false
    @State private var badgeSymbol: String
    @State private var tintHex: String
    @State private var selectedGroupID: UUID?
    @FocusState private var focusedField: FocusField?

    private enum FocusField: Hashable {
        case name
        case symbolSearch
        case emojiSearch
        case emojiCustom
    }

    private static let badgeChoices: [(String, String)] = [
        ("None", ""),
        ("Theme", "paintbrush.fill"),
        ("Code", "chevron.left.forwardslash.chevron.right"),
        ("Build", "hammer.fill"),
        ("Plugin", "powerplug.fill"),
        ("Globe", "globe"),
        ("Star", "star.fill")
    ]

    private static let colorChoices: [(name: String, hex: String)] = [
        ("None", ""),
        ("Magenta", "#E63080"),
        ("Crimson", "#EF4444"),
        ("Orange", "#F97316"),
        ("Amber", "#F59E0B"),
        ("Emerald", "#10B981"),
        ("Teal", "#14B8A6"),
        ("Cyan", "#06B6D4"),
        ("Blue", "#3B82F6"),
        ("Indigo", "#6366F1"),
        ("Violet", "#8B5CF6"),
        ("Slate", "#94A3B8")
    ]

    init(store: FavoritesStore, initial: SidebarNode, initialGroupID: UUID?, isNew: Bool) {
        self.store = store
        self.initial = initial
        self.initialGroupID = initialGroupID
        self.isNew = isNew
        _name = State(initialValue: initial.name)
        _path = State(initialValue: initial.path ?? "")
        _isGroup = State(initialValue: initial.isGroup)
        switch initial.iconMode {
        case .auto:
            _iconTab = State(initialValue: .noneOrAuto)
            _symbolName = State(initialValue: "folder")
            _symbolStyle = State(initialValue: .outline)
            _emojiText = State(initialValue: "📁")
            _imagePath = State(initialValue: "")
        case .symbol(let s):
            _iconTab = State(initialValue: .symbol)
            _symbolName = State(initialValue: s)
            _symbolStyle = State(initialValue: SidebarIconCatalog.inferredStyle(for: s))
            _emojiText = State(initialValue: "📁")
            _imagePath = State(initialValue: "")
        case .emoji(let e):
            _iconTab = State(initialValue: .emoji)
            _symbolName = State(initialValue: "folder")
            _symbolStyle = State(initialValue: .outline)
            let normalized = SidebarIconCatalog.extractSingleEmoji(from: e, previous: "")
            _emojiText = State(initialValue: normalized.isEmpty ? "📁" : normalized)
            _imagePath = State(initialValue: "")
        case .imageFile(let p):
            _iconTab = State(initialValue: .image)
            _symbolName = State(initialValue: "folder")
            _symbolStyle = State(initialValue: .outline)
            _emojiText = State(initialValue: "📁")
            _imagePath = State(initialValue: p)
        }
        _badgeSymbol = State(initialValue: initial.badgeSymbol ?? "")
        _tintHex = State(initialValue: initial.tintHex ?? "")
        _selectedGroupID = State(initialValue: initialGroupID)
    }

    var previewNode: SidebarNode {
        let mode: SidebarIconMode
        switch iconTab {
        case .noneOrAuto:
            mode = .auto
        case .symbol:
            let cleaned = symbolName.trimmingCharacters(in: .whitespacesAndNewlines)
            mode = .symbol(cleaned.isEmpty ? "folder" : cleaned)
        case .emoji:
            let normalized = SidebarIconCatalog.extractSingleEmoji(from: emojiText, previous: "")
            mode = .emoji(normalized.isEmpty ? "📁" : normalized)
        case .image:
            let cleaned = imagePath.trimmingCharacters(in: .whitespacesAndNewlines)
            mode = cleaned.isEmpty ? .auto : .imageFile(cleaned)
        }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return SidebarNode(
            id: initial.id,
            name: trimmedName.isEmpty ? (isGroup ? "Untitled Group" : "Untitled") : trimmedName,
            path: isGroup ? nil : path,
            iconMode: mode,
            badgeSymbol: isGroup || badgeSymbol.isEmpty ? nil : badgeSymbol,
            tintHex: tintHex.isEmpty ? nil : tintHex,
            isCollapsed: initial.isCollapsed,
            children: initial.children
        )
    }

    private var accent: Color { AppTheme.shared.accentColor }
    private var resolvedTint: Color { tintHex.isEmpty ? accent : (Color(hex: tintHex) ?? accent) }
    private var canSave: Bool { isGroup || !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var customColorBinding: Binding<Color> {
        Binding(
            get: { Color(hex: tintHex) ?? accent },
            set: { newColor in
                if let hex = newColor.hexString { tintHex = hex }
            }
        )
    }

    private var isCustomColorSelected: Bool {
        !tintHex.isEmpty && !Self.colorChoices.contains { $0.hex.caseInsensitiveCompare(tintHex) == .orderedSame }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerSection
            detailsCard
            iconSection
            footerSection
        }
        .padding(20)
        .frame(width: 550)
        .background(scheme == .dark ? Color(nsColor: .windowBackgroundColor) : Color(nsColor: .windowBackgroundColor))
        .onAppear {
            if isNew && name.isEmpty { focusedField = .name }
        }
    }

    // MARK: - Header + Live Sidebar Preview

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 12) {
            previewBadge
            VStack(alignment: .leading, spacing: 2) {
                Text(isGroup ? (isNew ? "New Group" : "Edit Group") : (isNew ? "Pin Folder to Favorites" : "Customize Favorite"))
                    .font(.title3.bold())
                Text(isGroup ? "Collapsible sidebar heading with custom icon and color." : "Shortcut with your own name, icon, badge, and accent.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            sidebarPreviewPill
        }
    }

    private var previewBadge: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.primary.opacity(scheme == .dark ? 0.08 : 0.05))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
            if isGroup && previewNode.iconMode == .auto {
                if let tint = previewNode.tintHex.flatMap(Color.init(hex:)) {
                    Circle().fill(tint).frame(width: 14, height: 14)
                } else {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.secondary)
                }
            } else {
                SidebarNodeIcon(node: previewNode, size: 24)
            }
        }
        .frame(width: 44, height: 44)
    }

    private var sidebarPreviewPill: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("SIDEBAR PREVIEW")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
                .tracking(0.6)
            HStack(spacing: 6) {
                if isGroup {
                    let tint = previewNode.tintHex.flatMap(Color.init(hex:))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(tint ?? .secondary)
                    if previewNode.iconMode != .auto {
                        SidebarNodeIcon(node: previewNode, size: 14)
                    } else if let tint {
                        Circle().fill(tint).frame(width: 6, height: 6)
                    }
                    Text(previewNode.name)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    SidebarNodeIcon(node: previewNode, size: 16)
                    Text(previewNode.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let tint = previewNode.tintHex.flatMap(Color.init(hex:)) {
                        Circle().fill(tint).frame(width: 6, height: 6)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(minWidth: 130, maxWidth: 190, alignment: .leading)
            .background(SkeuoTokens.sidebarChassis(scheme), in: .rect(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.1), lineWidth: 1))
        }
    }

    // MARK: - Details & Color Card

    private var detailsCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                Text("Display Label")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 88, alignment: .trailing)
                TextField(isGroup ? "Group name" : "Favorite name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .focused($focusedField, equals: .name)
            }

            if !isGroup {
                HStack(spacing: 10) {
                    Text("Target Folder")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 88, alignment: .trailing)
                    TextField("/path/to/folder", text: $path)
                        .textFieldStyle(.roundedBorder)
                    Button("Choose…") { chooseFolder() }
                        .controlSize(.regular)
                }

                HStack(spacing: 10) {
                    Text("Group")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 88, alignment: .trailing)
                    Picker("", selection: $selectedGroupID) {
                        Text("Top Level").tag(UUID?.none)
                        ForEach(store.groups) { g in
                            Text(g.name).tag(Optional(g.id))
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Text("Badge")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 8)
                    Picker("", selection: $badgeSymbol) {
                        ForEach(Self.badgeChoices, id: \.1) { title, sym in
                            Text(title).tag(sym)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 118)
                }
            }

            HStack(alignment: .center, spacing: 10) {
                Text("Color Accent")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 88, alignment: .trailing)

                HStack(spacing: 5) {
                    ForEach(Self.colorChoices, id: \.hex) { choice in
                        colorSwatch(name: choice.name, hex: choice.hex)
                    }
                    Divider().frame(height: 16).padding(.horizontal, 2)
                    ColorPicker("", selection: customColorBinding, supportsOpacity: false)
                        .labelsHidden()
                        .controlSize(.small)
                        .fixedSize()
                        .overlay {
                            if isCustomColorSelected {
                                Capsule().strokeBorder(Color.primary, lineWidth: 1.5).padding(-2)
                            }
                        }
                        .help("Custom Color")
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(cardFill, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(cardBorder, lineWidth: 1))
    }

    private func colorSwatch(name: String, hex: String) -> some View {
        let selected = tintHex.caseInsensitiveCompare(hex) == .orderedSame
        return Button {
            tintHex = hex
        } label: {
            ZStack {
                if hex.isEmpty {
                    Circle()
                        .fill(Color.primary.opacity(0.06))
                        .frame(width: 17, height: 17)
                    Circle()
                        .strokeBorder(.secondary.opacity(0.6), lineWidth: 1.25)
                        .frame(width: 17, height: 17)
                    Image(systemName: "nosign")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                } else {
                    Circle()
                        .fill(Color(hex: hex) ?? .gray)
                        .frame(width: 17, height: 17)
                        .overlay(Circle().strokeBorder(.black.opacity(0.18), lineWidth: 0.5))
                }
                if selected {
                    Circle()
                        .strokeBorder(scheme == .dark ? .white : Color.primary, lineWidth: 1.75)
                        .frame(width: 21, height: 21)
                }
            }
            .frame(width: 21, height: 21)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel("Color \(name)")
    }

    // MARK: - Icon Source Section

    private var iconSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Icon")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if iconTab == .symbol {
                    Text(symbolName)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.tertiary)
                } else if iconTab == .emoji {
                    if let match = SidebarIconCatalog.allEmojis.first(where: { $0.character == emojiText }) {
                        Text("\(match.character) \(match.name)")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    } else if !emojiText.isEmpty {
                        Text(emojiText)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            iconSourceBar

            Group {
                switch iconTab {
                case .noneOrAuto:
                    noneOrAutoPane
                case .symbol:
                    symbolPickerPane
                case .emoji:
                    emojiPickerPane
                case .image:
                    customImagePane
                }
            }
        }
        .padding(14)
        .background(cardFill, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(cardBorder, lineWidth: 1))
    }

    private var iconSourceBar: some View {
        HStack(spacing: 3) {
            sourceTabButton(.noneOrAuto, title: isGroup ? "None" : "Folder Auto", systemImage: isGroup ? "circle.dotted" : "folder")
            sourceTabButton(.symbol, title: "Symbols", systemImage: "square.grid.2x2")
            sourceTabButton(.emoji, title: "Emoji", systemImage: "face.smiling")
            sourceTabButton(.image, title: "Custom Image", systemImage: "photo")
        }
        .padding(3)
        .background(Color.primary.opacity(scheme == .dark ? 0.08 : 0.06), in: .rect(cornerRadius: 8))
    }

    private func sourceTabButton(_ tab: IconSourceTab, title: String, systemImage: String) -> some View {
        let active = iconTab == tab
        return Button {
            withAnimation(.easeOut(duration: 0.14)) {
                iconTab = tab
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: active ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(active ? .white : .primary.opacity(0.85))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .padding(.horizontal, 6)
            .background {
                if active {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var noneOrAutoPane: some View {
        HStack(spacing: 10) {
            Image(systemName: isGroup ? "circle.fill" : "folder.fill")
                .font(.system(size: 14))
                .foregroundStyle(resolvedTint)
                .frame(width: 26, height: 26)
                .background(resolvedTint.opacity(0.14), in: .rect(cornerRadius: 6))
            Text(isGroup
                 ? "No icon will be shown. The group displays its disclosure arrow and optional color dot."
                 : "Uses the folder’s own macOS icon (including custom brand icons), or your themed folder icon.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color.primary.opacity(scheme == .dark ? 0.04 : 0.03), in: .rect(cornerRadius: 8))
    }

    // MARK: - SF Symbols Picker (Line + Filled, Searchable, Categorized)

    private var filteredSymbols: [SidebarIconCatalog.SymbolItem] {
        SidebarIconCatalog.symbols(in: symbolCategory, matching: symbolSearch)
    }

    private var directCustomSymbolMatch: String? {
        let query = symbolSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, SidebarIconCatalog.symbolExists(query) else { return nil }
        let alreadyExact = filteredSymbols.contains {
            $0.baseName.caseInsensitiveCompare(query) == .orderedSame
                || $0.resolvedName(for: symbolStyle).caseInsensitiveCompare(query) == .orderedSame
        }
        return alreadyExact ? nil : query
    }

    private var symbolPickerPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                searchField(text: $symbolSearch, placeholder: "Search symbols or enter any SF Symbol name…", focus: .symbolSearch) {
                    if let custom = directCustomSymbolMatch {
                        symbolName = custom
                    } else if let first = filteredSymbols.first {
                        symbolName = first.resolvedName(for: symbolStyle)
                    }
                }

                // Line vs Filled toggle
                HStack(spacing: 2) {
                    ForEach(SidebarIconCatalog.SymbolStyle.allCases) { style in
                        let active = symbolStyle == style
                        Button {
                            symbolStyle = style
                            syncSelectedSymbolToStyle(style)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: style == .outline ? "star" : "star.fill")
                                    .font(.system(size: 10))
                                Text(style.rawValue)
                                    .font(.system(size: 11, weight: active ? .semibold : .medium))
                            }
                            .foregroundStyle(active ? .white : .secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(active ? accent : .clear, in: .rect(cornerRadius: 5))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(Color.primary.opacity(scheme == .dark ? 0.08 : 0.06), in: .rect(cornerRadius: 7))
            }

            categoryStrip(
                items: SidebarIconCatalog.SymbolCategory.allCases,
                selected: symbolCategory,
                label: \.rawValue
            ) { symbolCategory = $0 }

            if let custom = directCustomSymbolMatch {
                Button {
                    symbolName = custom
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: custom)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(resolvedTint)
                            .frame(width: 24, height: 24)
                            .background(resolvedTint.opacity(0.15), in: .rect(cornerRadius: 5))
                        Text("Use macOS SF Symbol “\(custom)”")
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                        Image(systemName: "plus.circle.fill")
                            .foregroundStyle(accent)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(accent.opacity(0.12), in: .rect(cornerRadius: 7))
                }
                .buttonStyle(.plain)
            }

            ScrollView {
                let symbols = filteredSymbols
                if symbols.isEmpty && directCustomSymbolMatch == nil {
                    emptySearchState("No matching symbols", hint: "Try another keyword or type any exact macOS SF Symbol name.")
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 10), spacing: 4) {
                        ForEach(symbols) { item in
                            let resolved = item.resolvedName(for: symbolStyle)
                            let selected = symbolName == resolved
                                || (symbolStyle == .outline && symbolName == item.baseName)
                            Button {
                                symbolName = resolved
                            } label: {
                                Image(systemName: resolved)
                                    .font(.system(size: 15, weight: .regular))
                                    .foregroundStyle(selected ? resolvedTint : .primary.opacity(0.88))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 36)
                                    .background(selected ? resolvedTint.opacity(0.18) : Color.primary.opacity(scheme == .dark ? 0.04 : 0.03), in: .rect(cornerRadius: 7))
                                    .overlay {
                                        if selected {
                                            RoundedRectangle(cornerRadius: 7)
                                                .strokeBorder(resolvedTint, lineWidth: 1.5)
                                        }
                                    }
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(resolved)
                            .accessibilityLabel(resolved)
                        }
                    }
                    .padding(4)
                }
            }
            .frame(height: 205)
            .background(pickerWellFill, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(cardBorder, lineWidth: 1))
        }
    }

    private func syncSelectedSymbolToStyle(_ style: SidebarIconCatalog.SymbolStyle) {
        let base = SidebarIconCatalog.baseSymbolName(for: symbolName)
        if let item = SidebarIconCatalog.allSymbols.first(where: { $0.baseName == base }) {
            symbolName = item.resolvedName(for: style)
        } else {
            switch style {
            case .outline:
                symbolName = base
            case .filled:
                let filled = base.hasSuffix(".fill") ? base : "\(base).fill"
                if SidebarIconCatalog.symbolExists(filled) { symbolName = filled }
            }
        }
    }

    // MARK: - Emoji Picker (Searchable, Categorized, Live Custom/System Picker)

    private var filteredEmojis: [SidebarIconCatalog.EmojiItem] {
        SidebarIconCatalog.emojis(in: emojiCategory, matching: emojiSearch)
    }

    private var emojiPickerPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                searchField(text: $emojiSearch, placeholder: "Search emojis (rocket, design, home, heart…)", focus: .emojiSearch) {
                    if let first = filteredEmojis.first {
                        emojiText = first.character
                    }
                }

                // Live single-emoji input box (also receives clicks from macOS Character Viewer)
                HStack(spacing: 5) {
                    TextField("📁", text: $emojiText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 16))
                        .multilineTextAlignment(.center)
                        .frame(width: 32, height: 25)
                        .background(Color.primary.opacity(scheme == .dark ? 0.08 : 0.06), in: .rect(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(cardBorder, lineWidth: 1))
                        .focused($focusedField, equals: .emojiCustom)
                        .onChange(of: emojiText) { oldValue, newValue in
                            let normalized = SidebarIconCatalog.extractSingleEmoji(from: newValue, previous: oldValue)
                            if normalized != newValue {
                                emojiText = normalized
                            }
                        }
                        .help("Type or paste any emoji here")

                    Button {
                        focusedField = .emojiCustom
                        DispatchQueue.main.async {
                            NSApp.orderFrontCharacterPalette(nil)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "face.smiling")
                                .font(.system(size: 11))
                            Text("All Emojis…")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Open the full macOS Emoji & Symbols viewer (⌃⌘Space)")
                }
            }

            categoryStrip(
                items: SidebarIconCatalog.EmojiCategory.allCases,
                selected: emojiCategory,
                label: \.rawValue
            ) { emojiCategory = $0 }

            ScrollView {
                let emojis = filteredEmojis
                if emojis.isEmpty {
                    emptySearchState("No matching emojis", hint: "Try another keyword or click “All Emojis…” for the full macOS picker.")
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 10), spacing: 4) {
                        ForEach(emojis) { item in
                            let selected = emojiText == item.character
                            Button {
                                emojiText = item.character
                            } label: {
                                Text(item.character)
                                    .font(.system(size: 20))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 36)
                                    .background(selected ? accent.opacity(0.22) : Color.primary.opacity(scheme == .dark ? 0.04 : 0.03), in: .rect(cornerRadius: 7))
                                    .overlay {
                                        if selected {
                                            RoundedRectangle(cornerRadius: 7)
                                                .strokeBorder(accent, lineWidth: 1.5)
                                        }
                                    }
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(item.name)
                            .accessibilityLabel(item.name)
                        }
                    }
                    .padding(4)
                }
            }
            .frame(height: 205)
            .background(pickerWellFill, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(cardBorder, lineWidth: 1))
        }
    }

    // MARK: - Custom Image Picker

    private var customImagePane: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.primary.opacity(scheme == .dark ? 0.06 : 0.04))
                    if !imagePath.isEmpty, let img = AppTheme.shared.picture(at: imagePath) {
                        Image(nsImage: img)
                            .resizable()
                            .scaledToFit()
                            .padding(6)
                    } else {
                        Image(systemName: "photo.badge.plus")
                            .font(.system(size: 20))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 54, height: 54)
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(imageDropTargeted ? accent : cardBorder, lineWidth: imageDropTargeted ? 2 : 1))

                VStack(alignment: .leading, spacing: 4) {
                    Text(imagePath.isEmpty ? "Drop an image here or choose a file" : URL(fileURLWithPath: imagePath).lastPathComponent)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                    Text(imagePath.isEmpty ? "Supports PNG, SVG, ICNS, JPEG, WebP, and TIFF." : imagePath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
                if !imagePath.isEmpty {
                    Button("Clear") { imagePath = "" }
                        .controlSize(.small)
                }
                Button("Choose Image…") { chooseImage() }
                    .controlSize(.regular)
            }
            .padding(12)
            .background(pickerWellFill, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(imageDropTargeted ? accent : cardBorder, style: StrokeStyle(lineWidth: imageDropTargeted ? 2 : 1, dash: imagePath.isEmpty ? [5, 4] : [])))
            .onDrop(of: [.fileURL], isTargeted: $imageDropTargeted) { providers in
                handleImageDrop(providers)
            }
        }
    }

    // MARK: - Footer

    private var footerSection: some View {
        HStack {
            if iconTab != .noneOrAuto || !tintHex.isEmpty {
                Button("Reset Appearance") {
                    iconTab = .noneOrAuto
                    tintHex = ""
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button(isNew ? "Add" : "Save") { saveAndDismiss() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
        }
    }

    private func saveAndDismiss() {
        let built = previewNode
        if isNew {
            if built.isGroup {
                store.nodes.append(built)
                store.save()
            } else {
                store.addFolder(built, toGroup: selectedGroupID)
            }
        } else {
            store.update(built, targetGroupID: selectedGroupID)
        }
        dismiss()
    }

    // MARK: - Shared UI Helpers

    private var cardFill: Color {
        Color.primary.opacity(scheme == .dark ? 0.045 : 0.03)
    }

    private var pickerWellFill: Color {
        scheme == .dark ? Color.black.opacity(0.24) : Color.white.opacity(0.65)
    }

    private var cardBorder: Color {
        Color.primary.opacity(scheme == .dark ? 0.09 : 0.1)
    }

    private func searchField(text: Binding<String>, placeholder: String, focus: FocusField, onSubmit: @escaping () -> Void = {}) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($focusedField, equals: focus)
                .onSubmit(onSubmit)
            if !text.wrappedValue.isEmpty {
                Button {
                    text.wrappedValue = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5.5)
        .background(Color.primary.opacity(scheme == .dark ? 0.08 : 0.06), in: .rect(cornerRadius: 7))
    }

    private func categoryStrip<T: Identifiable & Equatable>(
        items: [T],
        selected: T,
        label: KeyPath<T, String>,
        onSelect: @escaping (T) -> Void
    ) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(items) { item in
                    let active = item == selected
                    Button {
                        onSelect(item)
                    } label: {
                        Text(item[keyPath: label])
                            .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? .white : .secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(active ? accent : Color.primary.opacity(scheme == .dark ? 0.07 : 0.06), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 1)
            .padding(.trailing, 12)
        }
        .scrollIndicators(.hidden)
        .mask {
            HStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 18)
            }
        }
    }

    private func emptySearchState(_ title: String, hint: String) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(hint)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 190)
        .padding()
    }

    // MARK: - File Pickers & Drop

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if !path.isEmpty { panel.directoryURL = URL(fileURLWithPath: path) }
        if panel.runModal() == .OK, let url = panel.url {
            path = url.path
            if name.isEmpty { name = FavoritesStore.suggestedNode(for: url).name }
        }
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.png, .jpeg, .svg, .icns, .tiff, .webP]
        if panel.runModal() == .OK, let url = panel.url { imagePath = url.path }
    }

    private func handleImageDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        let allowed: Set<String> = ["png", "jpg", "jpeg", "svg", "icns", "tiff", "tif", "webp"]
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            guard let data = item as? Data,
                  let url = URL(dataRepresentation: data, relativeTo: nil),
                  allowed.contains(url.pathExtension.lowercased()) else { return }
            Task { @MainActor in
                imagePath = url.path
            }
        }
        return true
    }
}

extension Color {
    var hexString: String? {
        guard let rgb = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        let r = Int(round(max(0, min(1, rgb.redComponent)) * 255))
        let g = Int(round(max(0, min(1, rgb.greenComponent)) * 255))
        let b = Int(round(max(0, min(1, rgb.blueComponent)) * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}
