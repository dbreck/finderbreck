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

enum ListColumnID: String, CaseIterable, Codable, Identifiable {
    case size = "Size"
    case modified = "Modified"
    case created = "Created"
    case kind = "Kind"
    case ext = "Extension"
    case tags = "Tags"
    case permissions = "Permissions"

    var id: String { rawValue }
    var defaultWidth: CGFloat {
        switch self {
        case .size: return 84
        case .modified: return 132
        case .created: return 132
        case .kind: return 140
        case .ext: return 74
        case .tags: return 110
        case .permissions: return 92
        }
    }
    static let defaults: [ListColumnID] = [.size, .modified, .kind]
}

enum ListDensity: String, CaseIterable, Codable, Identifiable {
    case compact = "Compact"
    case comfortable = "Comfortable"
    var id: String { rawValue }
    var rowHeight: CGFloat { self == .compact ? 23 : 28 }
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
    var density: ListDensity {
        didSet { preferences.set(density.rawValue, forKey: "theme.density") }
    }
    var terminalFollowsFolder: Bool {
        didSet { preferences.set(terminalFollowsFolder, forKey: "terminal.followsFolder") }
    }
    var visibleListColumns: [ListColumnID] {
        didSet {
            if let data = try? JSONEncoder().encode(visibleListColumns) {
                preferences.set(data, forKey: "list.visibleColumns")
            }
        }
    }

    func isListColumnVisible(_ column: ListColumnID) -> Bool {
        visibleListColumns.contains(column)
    }

    func toggleListColumn(_ column: ListColumnID) {
        if let idx = visibleListColumns.firstIndex(of: column) {
            visibleListColumns.remove(at: idx)
        } else {
            visibleListColumns.append(column)
        }
    }

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        accent = AccentPreset(rawValue: preferences.string(forKey: "theme.accent") ?? "") ?? .magenta
        appearance = AppAppearance(rawValue: preferences.string(forKey: "theme.appearance") ?? "") ?? .dark
        tintOrdinaryFolders = preferences.object(forKey: "theme.tintFolders") as? Bool ?? true
        density = ListDensity(rawValue: preferences.string(forKey: "theme.density") ?? "") ?? .compact
        terminalFollowsFolder = preferences.object(forKey: "terminal.followsFolder") as? Bool ?? true
        if let data = preferences.data(forKey: "list.visibleColumns"),
           let saved = try? JSONDecoder().decode([ListColumnID].self, from: data) {
            visibleListColumns = saved
        } else {
            visibleListColumns = ListColumnID.defaults
        }
    }

    var accentColor: Color { accent.swiftUIColor }

    /// Returns the real custom icon if a folder has one (client logos, macOS folder customization, packages, apps),
    /// or a crisp tinted folder icon for ordinary folders when tinting is enabled.
    func icon(for url: URL, isDirectory: Bool) -> NSImage {
        let path = url.path
        if isDirectory, tintOrdinaryFolders, accent != .system, !hasCustomIcon(url) {
            let key = accent.rawValue
            if let cached = tintedFolderCache[key] { return cached }
            let rendered = makeTintedFolderIcon(color: accent.nsColor)
            tintedFolderCache[key] = rendered
            return rendered
        }
        return NSWorkspace.shared.icon(forFile: path)
    }

    func hasCustomIcon(_ url: URL) -> Bool {
        let path = url.path
        let fm = FileManager.default
        if fm.fileExists(atPath: path + "/Icon\r") { return true }
        // Check macOS 26 folder customization xattr or FinderInfo custom-icon bit
        if getxattr(path, "com.apple.icon.folder#S", nil, 0, 0, XATTR_NOFOLLOW) > 0 { return true }
        var finderInfo = [UInt8](repeating: 0, count: 32)
        if getxattr(path, "com.apple.FinderInfo", &finderInfo, 32, 0, XATTR_NOFOLLOW) >= 10 {
            // kHasCustomIcon = 0x0400 in bytes 8..9 (big-endian)
            if (finderInfo[8] & 0x04) != 0 { return true }
        }
        // Preserve special macOS folders, apps, bundles, and mounted volumes
        if let values = try? url.resourceValues(forKeys: [.isPackageKey, .isVolumeKey]),
           values.isPackage == true || values.isVolume == true {
            return true
        }
        let home = fm.homeDirectoryForCurrentUser.path
        let special = Set(["/", "/Applications", "/System", "/Library", "/Users",
                           home, home + "/Desktop", home + "/Documents", home + "/Downloads",
                           home + "/Pictures", home + "/Movies", home + "/Music", home + "/Public"])
        if special.contains(url.standardizedFileURL.path) { return true }
        return false
    }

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
        Image(nsImage: theme.icon(for: url, isDirectory: isDirectory))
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
    @Bindable var theme = AppTheme.shared
    @Bindable var updater = UpdateChecker.shared
    @Bindable var defaultBrowser = DefaultFileBrowserManager.shared
    var body: some View {
        TabView {
            Form {
                Picker("Appearance", selection: $theme.appearance) {
                    ForEach(AppAppearance.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Accent & Folder Tint")
                    HStack(spacing: 10) {
                        ForEach(AccentPreset.allCases) { preset in
                            Button {
                                theme.accent = preset
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(preset.swiftUIColor)
                                        .frame(width: 22, height: 22)
                                    if theme.accent == preset {
                                        Circle()
                                            .strokeBorder(.white, lineWidth: 2)
                                            .frame(width: 22, height: 22)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .help(preset.rawValue)
                        }
                    }
                }

                Toggle("Tint ordinary folder icons (preserves custom client/brand logos)", isOn: $theme.tintOrdinaryFolders)

                Picker("Row Density", selection: $theme.density) {
                    ForEach(ListDensity.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
            }
            .formStyle(.grouped)
            .tabItem { Label("Appearance", systemImage: "paintbrush") }

            Form {
                Toggle("Embedded Terminal follows active folder when idle", isOn: $theme.terminalFollowsFolder)
                Text("When enabled, switching folders sends cd only when the shell is sitting idle at a prompt, never into vim, Claude, or a running command.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
            .tabItem { Label("Terminal", systemImage: "terminal") }

            Form {
                Toggle("Automatically check for updates on launch", isOn: $updater.automaticallyCheckOnLaunch)
                LabeledContent("Installed Version", value: "v\(updater.currentVersionString)")
                if let checked = updater.lastChecked {
                    LabeledContent("Last Checked", value: checked.formatted(date: .abbreviated, time: .shortened))
                }
                Button("Check for Updates Now…") {
                    updater.checkManually()
                }
                Text("Updates are downloaded from GitHub Releases and verified against FinderBreck's Apple Developer ID signature before installing.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
            .tabItem { Label("Updates", systemImage: "arrow.down.circle") }

            Form {
                LabeledContent("Current Default File Viewer") {
                    Text(defaultBrowser.isDefaultFileBrowser ? "FinderBreck" : defaultBrowser.currentFileViewerBundleID)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(defaultBrowser.isDefaultFileBrowser ? .green : .secondary)
                }

                HStack(spacing: 10) {
                    Button("Set FinderBreck as Default") {
                        defaultBrowser.setFinderBreckAsDefault()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(defaultBrowser.isDefaultFileBrowser)

                    Button("Restore Apple Finder") {
                        defaultBrowser.restoreAppleFinderAsDefault()
                    }
                    .disabled(!defaultBrowser.isDefaultFileBrowser)
                }

                if let msg = defaultBrowser.statusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text("Routes “Show in Finder”, “Reveal in Finder”, Terminal “open .”, and folder launches from other apps into FinderBreck. macOS always reserves Desktop icons and standard Open/Save dialogs for Apple Finder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
            .onAppear { defaultBrowser.refreshStatus() }
            .tabItem { Label("System", systemImage: "macwindow") }
        }
        .frame(width: 500, height: 340)
        .padding(8)
    }
}
