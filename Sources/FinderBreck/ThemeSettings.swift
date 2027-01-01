import SwiftUI
import AppKit
import Observation
import FinderBreckCore

enum AccentPreset: String, CaseIterable, Codable, Identifiable {
    case magenta = "Magenta"
    case crimson = "Crimson"
    case coral = "Coral"
    case amber = "Amber"
    case emerald = "Emerald"
    case cyan = "Cyan"
    case indigo = "Indigo"
    case violet = "Violet"
    case system = "System"

    var id: String { rawValue }

    var swiftUIColor: Color {
        switch self {
        case .magenta: return Color(red: 0.90, green: 0.19, blue: 0.50)
        case .crimson: return Color(red: 0.88, green: 0.22, blue: 0.30)
        case .coral: return Color(red: 0.96, green: 0.42, blue: 0.33)
        case .amber: return Color(red: 0.95, green: 0.65, blue: 0.16)
        case .emerald: return Color(red: 0.16, green: 0.74, blue: 0.50)
        case .cyan: return Color(red: 0.14, green: 0.68, blue: 0.88)
        case .indigo: return Color(red: 0.38, green: 0.42, blue: 0.94)
        case .violet: return Color(red: 0.62, green: 0.36, blue: 0.94)
        case .system: return .accentColor
        }
    }

    var nsColor: NSColor {
        switch self {
        case .magenta: return NSColor(calibratedRed: 0.90, green: 0.19, blue: 0.50, alpha: 1)
        case .crimson: return NSColor(calibratedRed: 0.88, green: 0.22, blue: 0.30, alpha: 1)
        case .coral: return NSColor(calibratedRed: 0.96, green: 0.42, blue: 0.33, alpha: 1)
        case .amber: return NSColor(calibratedRed: 0.95, green: 0.65, blue: 0.16, alpha: 1)
        case .emerald: return NSColor(calibratedRed: 0.16, green: 0.74, blue: 0.50, alpha: 1)
        case .cyan: return NSColor(calibratedRed: 0.14, green: 0.68, blue: 0.88, alpha: 1)
        case .indigo: return NSColor(calibratedRed: 0.38, green: 0.42, blue: 0.94, alpha: 1)
        case .violet: return NSColor(calibratedRed: 0.62, green: 0.36, blue: 0.94, alpha: 1)
        case .system: return .controlAccentColor
        }
    }
}

enum AppAppearance: String, CaseIterable, Codable, Identifiable {
    case system = "System"
    case dark = "Dark"
    case light = "Light"

    var id: String { rawValue }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }
}

@Observable @MainActor final class AppTheme {
    static let shared = AppTheme()
    @ObservationIgnored private let preferences: UserDefaults
    @ObservationIgnored private var tintedFolderCache: [String: NSImage] = [:]

    var accent: AccentPreset {
        didSet { preferences.set(accent.rawValue, forKey: "theme.accent"); tintedFolderCache.removeAll() }
    }
    var appearance: AppAppearance {
        didSet { preferences.set(appearance.rawValue, forKey: "theme.appearance") }
    }
    var tintOrdinaryFolders: Bool {
        didSet { preferences.set(tintOrdinaryFolders, forKey: "theme.tintFolders"); tintedFolderCache.removeAll() }
    }
    var terminalFollowsFolder: Bool {
        didSet { preferences.set(terminalFollowsFolder, forKey: "terminal.followsFolder") }
    }
    /// Toolbar item identifier -> `#RRGGBB` hex color. Absent means default macOS monochrome.
    var toolbarButtonColors: [String: String] {
        didSet {
            if let data = try? JSONEncoder().encode(toolbarButtonColors) {
                preferences.set(data, forKey: "theme.toolbarButtonColors")
            }
        }
    }
    var toolbarColorStyle: ToolbarColorStyle {
        didSet {
            preferences.set(toolbarColorStyle.rawValue, forKey: "theme.toolbarColorStyle")
        }
    }

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        accent = AccentPreset(rawValue: preferences.string(forKey: "theme.accent") ?? "") ?? .magenta
        appearance = AppAppearance(rawValue: preferences.string(forKey: "theme.appearance") ?? "") ?? .dark
        tintOrdinaryFolders = preferences.object(forKey: "theme.tintFolders") as? Bool ?? true
        terminalFollowsFolder = preferences.object(forKey: "terminal.followsFolder") as? Bool ?? true
        toolbarButtonColors = preferences.data(forKey: "theme.toolbarButtonColors")
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        toolbarColorStyle = ToolbarColorStyle(rawValue: preferences.string(forKey: "theme.toolbarColorStyle") ?? "") ?? .icon
    }

    func toolbarColor(for id: String) -> Color? {
        guard let hex = toolbarButtonColors[id], !hex.isEmpty else { return nil }
        return Color(hex: hex)
    }

    func toolbarNSColor(for id: String) -> NSColor? {
        guard let hex = toolbarButtonColors[id], !hex.isEmpty else { return nil }
        return NSColor(hexString: hex)
    }

    func setToolbarColor(_ hex: String?, for id: String) {
        var next = toolbarButtonColors
        let cleaned = hex?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if cleaned.isEmpty {
            next.removeValue(forKey: id)
        } else {
            next[id] = cleaned.uppercased()
        }
        toolbarButtonColors = next
    }

    func applyToolbarPreset(_ colors: [String: String]) {
        toolbarButtonColors = colors
    }

    func resetToolbarColors() {
        toolbarButtonColors = [:]
    }

    var accentColor: Color { accent.swiftUIColor }

    @ObservationIgnored private var selectionColors: [AccentPreset: NSColor] = [:]
    /// The accent, darkened just enough that white text on it meets 4.5:1.
    var selectionColor: NSColor {
        guard accent != .system else { return .selectedContentBackgroundColor }
        if let known = selectionColors[accent] { return known }
        var color = accent.nsColor
        while Self.contrastWithWhite(color) < 4.5, let darker = color.blended(withFraction: 0.06, of: .black) { color = darker }
        selectionColors[accent] = color
        return color
    }
    nonisolated static func contrastWithWhite(_ color: NSColor) -> Double {
        guard let rgb = color.usingColorSpace(.sRGB) else { return 21 }
        func linear(_ value: CGFloat) -> Double { value <= 0.04045 ? Double(value) / 12.92 : pow((Double(value) + 0.055) / 1.055, 2.4) }
        let luminance = 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
        return 1.05 / (luminance + 0.05)
    }

    /// What ordinary folders look like with the current accent.
    var folderIcon: NSImage {
        guard tintOrdinaryFolders, accent != .system else { return NSWorkspace.shared.icon(for: .folder) }
        if let cached = tintedFolderCache[accent.rawValue] { return cached }
        let rendered = makeTintedFolderIcon(color: accent.nsColor)
        tintedFolderCache[accent.rawValue] = rendered
        return rendered
    }

    /// Nil for a folder without an icon of its own.
    @ObservationIgnored private var customIcons: [String: NSImage?] = [:]
    /// Custom icons (client logos, macOS folder customization, apps) win over the tinted folder.
    func icon(for url: URL, isDirectory: Bool) -> NSImage {
        guard isDirectory else { return NSWorkspace.shared.icon(forFile: url.path) }
        if let known = customIcons[url.path] { return known ?? folderIcon }
        let custom = FileFacts.hasCustomIcon(url) ? NSWorkspace.shared.icon(forFile: url.path) : nil
        customIcons.updateValue(custom, forKey: url.path)
        return custom ?? folderIcon
    }
    /// Bumped when a folder turns out to have an icon other than the one being shown.
    private var iconsFound = 0
    @ObservationIgnored private var lookingFor: Set<String> = []
    /// Its own queue, so lookups held up by macOS or a server can't use up the threads that load folders.
    private static let iconQueue = DispatchQueue(label: "FinderBreck.icons", qos: .userInitiated, attributes: .concurrent)
    @ObservationIgnored private var lastShown: [String: NSImage] = [:]
    /// For the sidebar, tabs and anything else drawn before its folder has been read. macOS holds up the first look into
    /// Desktop or Documents until its permission question is answered, and a server can take as long as it likes, so this
    /// shows an ordinary folder at once and the folder's own icon when it is known.
    func iconWithoutWaiting(for url: URL) -> NSImage {
        _ = iconsFound
        let path = url.path
        if let known = customIcons[path] { return known ?? folderIcon }
        if lookingFor.insert(path).inserted {
            Task {
                let custom = await withCheckedContinuation { found in
                    Self.iconQueue.async { found.resume(returning: FileFacts.hasCustomIcon(url) ? NSWorkspace.shared.icon(forFile: path) : nil) }
                }
                lookingFor.remove(path)
                customIcons.updateValue(custom, forKey: path)
                let changed = custom != nil || lastShown[path] != nil
                lastShown[path] = custom
                if changed { iconsFound += 1 }
            }
        }
        return lastShown[path] ?? folderIcon
    }
    @ObservationIgnored private var images: [String: NSImage?] = [:]
    /// An icon macOS draws itself, such as a disk's.
    func image(for url: URL) -> NSImage { keep(url.path) { NSWorkspace.shared.icon(forFile: url.path) } ?? folderIcon }
    /// A picture the user chose as an icon.
    func picture(at path: String) -> NSImage? { keep("picture:" + path) { NSImage(contentsOfFile: path) } }
    private func keep(_ key: String, _ make: () -> NSImage?) -> NSImage? {
        if let known = images[key] { return known }
        let image = make(); images.updateValue(image, forKey: key)
        return image
    }
    /// Icons can change while another app is in front, so look again after switching back.
    func forgetCustomIcons() { customIcons = [:]; images = [:] }

    private func makeTintedFolderIcon(color: NSColor) -> NSImage {
        let size = NSSize(width: 64, height: 64)
        let image = NSImage(size: size, flipped: false) { rect in
            let backPath = NSBezierPath()
            let r = rect.insetBy(dx: 4, dy: 8)
            // Back tab + body
            backPath.move(to: NSPoint(x: r.minX + 5, y: r.maxY))
            backPath.line(to: NSPoint(x: r.minX + 20, y: r.maxY))
            backPath.line(to: NSPoint(x: r.minX + 25, y: r.maxY - 6))
            backPath.line(to: NSPoint(x: r.maxX - 5, y: r.maxY - 6))
            backPath.curve(to: NSPoint(x: r.maxX, y: r.maxY - 11),
                           controlPoint1: NSPoint(x: r.maxX - 2, y: r.maxY - 6),
                           controlPoint2: NSPoint(x: r.maxX, y: r.maxY - 8))
            backPath.line(to: NSPoint(x: r.maxX, y: r.minY + 5))
            backPath.curve(to: NSPoint(x: r.maxX - 5, y: r.minY),
                           controlPoint1: NSPoint(x: r.maxX, y: r.minY + 2),
                           controlPoint2: NSPoint(x: r.maxX - 2, y: r.minY))
            backPath.line(to: NSPoint(x: r.minX + 5, y: r.minY))
            backPath.curve(to: NSPoint(x: r.minX, y: r.minY + 5),
                           controlPoint1: NSPoint(x: r.minX + 2, y: r.minY),
                           controlPoint2: NSPoint(x: r.minX, y: r.minY + 2))
            backPath.line(to: NSPoint(x: r.minX, y: r.maxY - 5))
            backPath.curve(to: NSPoint(x: r.minX + 5, y: r.maxY),
                           controlPoint1: NSPoint(x: r.minX, y: r.maxY - 2),
                           controlPoint2: NSPoint(x: r.minX + 2, y: r.maxY))
            backPath.close()

            let darker = color.blended(withFraction: 0.25, of: .black) ?? color
            darker.setFill()
            backPath.fill()

            // Front flap with subtle top-to-bottom gradient
            let frontRect = NSRect(x: r.minX, y: r.minY, width: r.width, height: r.height - 9)
            let frontPath = NSBezierPath(roundedRect: frontRect, xRadius: 5, yRadius: 5)
            let lighter = color.blended(withFraction: 0.12, of: .white) ?? color
            let gradient = NSGradient(starting: lighter, ending: color)
            gradient?.draw(in: frontPath, angle: -90)

            // Crisp top highlight line
            NSColor.white.withAlphaComponent(0.22).setStroke()
            let highlight = NSBezierPath()
            highlight.move(to: NSPoint(x: frontRect.minX + 4, y: frontRect.maxY - 0.75))
            highlight.line(to: NSPoint(x: frontRect.maxX - 4, y: frontRect.maxY - 0.75))
            highlight.lineWidth = 1
            highlight.stroke()
            return true
        }
        return image
    }
}

extension FileTags.Color {
    var swiftUIColor: Color {
        switch self {
        case .none: return .clear
        case .gray: return .gray
        case .green: return Color(red: 0.24, green: 0.78, blue: 0.36)
        case .purple: return Color(red: 0.68, green: 0.36, blue: 0.92)
        case .blue: return Color(red: 0.20, green: 0.56, blue: 0.98)
        case .yellow: return Color(red: 0.96, green: 0.78, blue: 0.16)
        case .red: return Color(red: 0.95, green: 0.28, blue: 0.28)
        case .orange: return Color(red: 0.98, green: 0.56, blue: 0.18)
        }
    }

    var nsColor: NSColor {
        switch self {
        case .none: return .clear
        case .gray: return .systemGray
        case .green: return .systemGreen
        case .purple: return .systemPurple
        case .blue: return .systemBlue
        case .yellow: return .systemYellow
        case .red: return .systemRed
        case .orange: return .systemOrange
        }
    }
}

struct FileIcon: View {
    let url: URL
    let size: CGFloat
    var isDirectory: Bool = false
    @Bindable private var theme = AppTheme.shared
    var body: some View {
        Image(nsImage: isDirectory ? theme.iconWithoutWaiting(for: url) : theme.icon(for: url, isDirectory: false))
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
    }
}

struct TagDotsView: View {
    let colors: [FileTags.Color]
    var dotSize: CGFloat = 7
    var body: some View {
        if !colors.isEmpty {
            HStack(spacing: -2) {
                ForEach(Array(colors.prefix(4).enumerated()), id: \.offset) { _, color in
                    Circle()
                        .fill(color.swiftUIColor)
                        .overlay(Circle().stroke(.black.opacity(0.25), lineWidth: 0.5))
                        .frame(width: dotSize, height: dotSize)
                }
            }
        }
    }
}

struct SettingsView: View {
    @Bindable private var theme = AppTheme.shared
    @Bindable private var updater = UpdateChecker.shared
    private let defaultBrowser = DefaultFileBrowserManager.shared
    @AppStorage(DevAppLauncher.editorKey) private var editor = ""
    @AppStorage(DevAppLauncher.terminalKey) private var terminal = ""

    var body: some View {
        TabView {
            Form {
                Section {
                    Toggle("Make FinderBreck the default file browser", isOn: Binding(get: { defaultBrowser.isDefaultFileBrowser }, set: { defaultBrowser.makeDefault($0) }))
                    note("“Show in Finder” in other apps, “open .” in a terminal and folder links open here instead of in Apple Finder. The Desktop and the Open and Save panels always belong to Apple Finder.")
                    if let message = defaultBrowser.statusMessage { note(message) }
                }
                Section {
                    Toggle("Check for updates when FinderBreck opens", isOn: $updater.automaticallyCheckOnLaunch)
                    LabeledContent("Installed version", value: "v\(updater.currentVersionString)")
                    if let checked = updater.lastChecked { LabeledContent("Last checked", value: checked.formatted(date: .abbreviated, time: .shortened)) }
                    Button("Check for Updates…") { updater.checkManually() }
                    note("Updates come from GitHub Releases and are checked against FinderBreck’s Apple Developer ID before they are installed.")
                }
            }
            .formStyle(.grouped)
            .onAppear { defaultBrowser.refreshStatus() }
            .tabItem { Label("General", systemImage: "gearshape") }

            Form {
                Picker("Appearance", selection: $theme.appearance) { ForEach(AppAppearance.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                LabeledContent("Accent") { accents }
                Toggle("Tint folders with the accent color", isOn: $theme.tintOrdinaryFolders)
                note("Folders with their own icon, such as client logos, keep it.")
            }
            .formStyle(.grouped)
            .tabItem { Label("Appearance", systemImage: "paintbrush") }

            ToolbarColorsEditorContent()
                .padding(16)
                .tabItem { Label("Toolbar", systemImage: "paintpalette") }

            Form {
                Section("Everything") { InterfaceOptions() }
                Section("List View") { ItemOptions(mode: .list) }
                Section("List Columns") { ColumnOptions() }
                Section("Column View") { ItemOptions(mode: .columns) }
                Section("Icon View") { ItemOptions(mode: .icons) }
                Section("Files") { FileOptions() }
            }
            .formStyle(.grouped)
            .tabItem { Label("View", systemImage: "textformat.size") }

            Form {
                Section {
                    appPicker("Code editor", DevAppLauncher.installedEditors(), $editor)
                    appPicker("Terminal app", DevAppLauncher.installedTerminals(), $terminal)
                    note("Used by Open in Editor and Open in Terminal in the menus.")
                }
                Section {
                    Toggle("The built-in terminal follows the folder you’re in", isOn: $theme.terminalFollowsFolder)
                    note("It only changes folder while the shell is waiting at its prompt, never while something is running.")
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Developer", systemImage: "hammer") }
        }
        .frame(width: 620, height: 520)
    }

    private func note(_ text: String) -> some View { Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
    private func appPicker(_ title: String, _ apps: [DevAppLauncher.AppTarget], _ choice: Binding<String>) -> some View {
        Picker(title, selection: Binding(get: { apps.contains { $0.id == choice.wrappedValue } ? choice.wrappedValue : apps.first?.id ?? "" }, set: { choice.wrappedValue = $0 })) {
            if apps.isEmpty { Text("None installed").tag("") }
            ForEach(apps) { Text($0.name).tag($0.id) }
        }
        .disabled(apps.isEmpty)
    }
    private var accents: some View {
        HStack(spacing: 8) {
            ForEach(AccentPreset.allCases) { preset in
                Button { theme.accent = preset } label: {
                    Circle().fill(preset.swiftUIColor).frame(width: 20, height: 20)
                        .overlay { if theme.accent == preset { Circle().strokeBorder(.white, lineWidth: 2).padding(2.5) } }
                }
                .buttonStyle(.press)
                .help(preset.rawValue)
                .accessibilityLabel(preset.rawValue)
                .accessibilityAddTraits(theme.accent == preset ? .isSelected : [])
            }
        }
    }
}
