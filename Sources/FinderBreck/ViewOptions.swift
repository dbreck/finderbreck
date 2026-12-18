import SwiftUI
import AppKit
import Observation

enum RowSpacing: String, CaseIterable, Codable, Identifiable {
    case compact = "Compact", regular = "Regular", roomy = "Roomy"
    var id: String { rawValue }
    var padding: CGFloat {
        switch self {
        case .compact: return 6
        case .regular: return 11
        case .roomy: return 18
        }
    }
}

/// Rows in List and Column View.
struct RowStyle: Codable, Equatable {
    static let textRange = 10.0...24.0
    static let iconRange = 14.0...64.0
    var text = 13.0
    var icon = 18.0
    var spacing = RowSpacing.compact

    /// One slider for "bigger" or "smaller": the icon keeps its proportion to the text.
    var size: Double {
        get { text }
        set {
            let ratio = icon / text
            text = min(Self.textRange.upperBound, max(Self.textRange.lowerBound, newValue))
            icon = min(Self.iconRange.upperBound, max(Self.iconRange.lowerBound, (text * ratio).rounded()))
        }
    }
}

struct GridStyle: Codable, Equatable {
    static let iconRange = 32.0...320.0
    static let textRange = 10.0...20.0
    var icon = 88.0
    var text = 12.0
    /// Pixel dimensions for images, size for everything else.
    var showsDetails = false
}

/// Row measurements with the zoom and font already applied.
struct RowMetrics: Equatable {
    let font: NSFont
    let detailFont: NSFont
    let icon: CGFloat
    let height: CGFloat
}

enum ListColumnID: String, CaseIterable, Codable, Identifiable {
    case size = "Size"
    case modified = "Modified"
    case created = "Created"
    case added = "Date Added"
    case lastOpened = "Date Last Opened"
    case kind = "Kind"
    case dimensions = "Dimensions"
    case ext = "Extension"
    case tags = "Tags"
    case permissions = "Permissions"
    case application = "Application"
    case comments = "Comments"
    case group = "Group"
    case info = "Info"
    case label = "Label"
    case owner = "Owner"
    case parent = "Parent"
    case path = "Path"
    case rating = "Rating"
    case version = "Version"

    var id: String { rawValue }
    static let defaults: [ListColumnID] = [.size, .modified, .kind]

    /// Path Finder–style display name for menus and View Options.
    var menuTitle: String {
        switch self {
        case .permissions: return "Access"
        case .modified: return "Date Modified"
        case .created: return "Date Created"
        default: return rawValue
        }
    }

    /// Concise title drawn in the table column header.
    var headerTitle: String {
        switch self {
        case .permissions: return "Access"
        case .lastOpened: return "Last Opened"
        default: return rawValue
        }
    }

    /// Columns that load metadata lazily off the main thread so big folders stay fast.
    var isAsync: Bool {
        switch self {
        case .dimensions, .info, .comments, .rating, .version, .application: return true
        default: return false
        }
    }

    static let alphabetical: [ListColumnID] = allCases.sorted { $0.menuTitle.localizedCaseInsensitiveCompare($1.menuTitle) == .orderedAscending }

    /// Text as wide as this column usually needs, so the default width follows the font and zoom.
    var sample: String {
        switch self {
        case .size: return "888.88 MB"
        case .modified, .created, .added, .lastOpened: return "Sep 28, 2028 at 10:08 AM"
        case .kind: return "Microsoft Excel Document"
        case .dimensions: return "8888 × 8888"
        case .ext: return ".markdown"
        case .tags: return "Work, Important"
        case .permissions: return "rwxr-xr-x"
        case .application: return "Visual Studio Code"
        case .comments: return "Client deliverable notes"
        case .group: return "wheelstaff"
        case .info: return "1920 × 1080"
        case .label: return "Orange"
        case .owner: return "administrator"
        case .parent: return "Documents"
        case .path: return "~/Documents/Projects/Client"
        case .rating: return "★★★★★"
        case .version: return "12.4.1"
        }
    }
    /// The least that can still be read. A narrow pane shrinks columns to this and no further.
    var shortest: String {
        switch self {
        case .size: return "888.8 MB"
        case .modified, .created, .added, .lastOpened: return "12/28/28"
        case .kind: return "Document"
        case .dimensions: return "8888 × 8888"
        case .ext: return ".html"
        case .tags: return "Work"
        case .permissions: return "rwxr-xr-x"
        case .application: return "Preview"
        case .comments: return "Comment"
        case .group: return "staff"
        case .info: return "12 items"
        case .label: return "Blue"
        case .owner: return "user"
        case .parent: return "Folder"
        case .path: return "~/Folder"
        case .rating: return "★★★★★"
        case .version: return "1.0"
        }
    }
    var sort: BrowserSort? {
        switch self {
        case .size: return .size
        case .modified: return .modified
        case .created: return .created
        case .added: return .added
        case .lastOpened: return .lastOpened
        case .kind: return .kind
        case .ext: return .ext
        case .permissions: return .access
        case .application: return .application
        case .comments: return .comments
        case .group: return .group
        case .info: return .info
        case .label: return .label
        case .owner: return .owner
        case .parent: return .parent
        case .path: return .path
        case .rating: return .rating
        case .tags: return .tags
        case .version: return .version
        case .dimensions: return nil
        }
    }
}

/// How big and how dense the browser looks. Applies everywhere; sorting and layout belong to each tab.
@Observable @MainActor final class ViewOptions {
    static let shared = ViewOptions()
    @ObservationIgnored private let preferences: UserDefaults

    static let zoomSteps = [0.8, 0.9, 1, 1.1, 1.25, 1.4, 1.6, 1.8]
    /// Scales the whole interface, like a browser's page zoom.
    var zoom: Double { didSet { preferences.set(zoom, forKey: "view.zoom") } }
    func zoomIn() { zoom = Self.zoomSteps.first { $0 > zoom + 0.001 } ?? zoom }
    func zoomOut() { zoom = Self.zoomSteps.last { $0 < zoom - 0.001 } ?? zoom }
    var zoomLabel: String { "\(Int((zoom * 100).rounded()))%" }

    /// Empty for the system font, a name from `systemDesigns`, or an installed family.
    var fontFamily: String { didSet { preferences.set(fontFamily, forKey: "view.fontFamily") } }
    static let systemDesigns: [(name: String, design: Font.Design, native: NSFontDescriptor.SystemDesign)] = [
        ("System Rounded", .rounded, .rounded), ("System Mono", .monospaced, .monospaced), ("System Serif", .serif, .serif)
    ]

    var list: RowStyle { didSet { save(list, "view.list") } }
    var columns: RowStyle { didSet { save(columns, "view.columns") } }
    var grid: GridStyle { didSet { save(grid, "view.grid") } }
    /// Show what is inside images, video, PDFs and fonts instead of a generic icon.
    var thumbnails: Bool { didSet { preferences.set(thumbnails, forKey: "view.thumbnails") } }
    var relativeDates: Bool { didSet { preferences.set(relativeDates, forKey: "view.relativeDates") } }
    /// Color names by Git state and fade ignored files.
    var gitColors: Bool { didSet { preferences.set(gitColors, forKey: "view.gitColors") } }
    var alternatingRows: Bool { didSet { preferences.set(alternatingRows, forKey: "view.alternatingRows") } }

    /// Visible List View columns after Name, in order.
    var listColumns: [ListColumnID] { didSet { save(listColumns, "list.visibleColumns") } }
    /// Widths the user dragged, at 100% zoom.
    var listColumnWidths: [String: Double] { didSet { preferences.set(listColumnWidths, forKey: "list.columnWidths") } }
    func toggleListColumn(_ column: ListColumnID) {
        if let index = listColumns.firstIndex(of: column) { listColumns.remove(at: index) }
        else { listColumns.append(column) }
    }
    func resetListColumns() { listColumns = ListColumnID.defaults; listColumnWidths = [:] }
    func width(of column: ListColumnID) -> CGFloat {
        if let saved = listColumnWidths[column.rawValue] { return saved * zoom }
        return width(showing: column.sample)
    }
    func leastWidth(of column: ListColumnID) -> CGFloat { width(showing: column.shortest) }
    private func width(showing text: String) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: metrics(list).detailFont]).width) + 18 }

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        func stored<T: Decodable>(_ key: String) -> T? { preferences.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
        let saved = preferences.object(forKey: "view.zoom") as? Double ?? 1
        zoom = min(Self.zoomSteps.last!, max(Self.zoomSteps.first!, saved))
        fontFamily = preferences.string(forKey: "view.fontFamily") ?? ""
        // "Comfortable" was the larger of the two row densities before View Options existed.
        let spacing: RowSpacing = preferences.string(forKey: "theme.density") == "Comfortable" ? .regular : .compact
        list = stored("view.list") ?? RowStyle(spacing: spacing)
        columns = stored("view.columns") ?? RowStyle(spacing: spacing)
        grid = stored("view.grid") ?? GridStyle()
        thumbnails = preferences.object(forKey: "view.thumbnails") as? Bool ?? true
        relativeDates = preferences.object(forKey: "view.relativeDates") as? Bool ?? true
        gitColors = preferences.object(forKey: "view.gitColors") as? Bool ?? true
        alternatingRows = preferences.object(forKey: "view.alternatingRows") as? Bool ?? true
        listColumns = stored("list.visibleColumns") ?? ListColumnID.defaults
        listColumnWidths = preferences.dictionary(forKey: "list.columnWidths") as? [String: Double] ?? [:]
    }
    private func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { preferences.set(data, forKey: key) }
    }

    /// The size the current view's slider controls.
    func itemSize(for mode: BrowserViewMode) -> Double {
        switch mode {
        case .list: return list.size
        case .columns: return columns.size
        case .icons: return grid.icon
        }
    }
    func setItemSize(_ size: Double, for mode: BrowserViewMode) {
        switch mode {
        case .list: list.size = size
        case .columns: columns.size = size
        case .icons: grid.icon = min(GridStyle.iconRange.upperBound, max(GridStyle.iconRange.lowerBound, size))
        }
    }
    static func sizeRange(for mode: BrowserViewMode) -> ClosedRange<Double> { mode == .icons ? GridStyle.iconRange : RowStyle.textRange }
    func isDefault(for mode: BrowserViewMode) -> Bool {
        switch mode {
        case .list: return list == RowStyle()
        case .columns: return columns == RowStyle()
        case .icons: return grid == GridStyle()
        }
    }
    func reset(_ mode: BrowserViewMode) {
        switch mode {
        case .list: list = RowStyle()
        case .columns: columns = RowStyle()
        case .icons: grid = GridStyle()
        }
    }

    // MARK: Type and measurements

    /// Half-point steps keep text crisp at in-between zooms.
    func points(_ size: CGFloat) -> CGFloat { (size * zoom * 2).rounded() / 2 }

    /// Interface text. Passing a design (paths, hex values) keeps it whatever font is chosen.
    func font(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design? = nil) -> Font {
        if let design { return .system(size: points(size), weight: weight, design: design) }
        if fontFamily.isEmpty { return .system(size: points(size), weight: weight) }
        if let system = Self.systemDesigns.first(where: { $0.name == fontFamily }) { return .system(size: points(size), weight: weight, design: system.design) }
        return .custom(fontFamily, fixedSize: points(size)).weight(weight)
    }
    func nsFont(_ size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let base = NSFont.systemFont(ofSize: points(size), weight: weight)
        guard !fontFamily.isEmpty else { return base }
        if let system = Self.systemDesigns.first(where: { $0.name == fontFamily }) {
            return base.fontDescriptor.withDesign(system.native).flatMap { NSFont(descriptor: $0, size: points(size)) } ?? base
        }
        let step = weight == .semibold || weight == .bold ? 9 : weight == .medium ? 6 : 5
        return NSFontManager.shared.font(withFamily: fontFamily, traits: [], weight: step, size: points(size)) ?? base
    }
    func metrics(_ style: RowStyle) -> RowMetrics {
        let font = nsFont(style.text), icon = (style.icon * zoom).rounded()
        let line = ceil(font.ascender - font.descender + font.leading)
        return RowMetrics(font: font, detailFont: nsFont(max(10, style.text - 0.5)), icon: icon,
            height: ceil(max(icon, line) + style.spacing.padding * zoom))
    }
    /// `height` is the whole cell: picture, two lines of name and the optional details.
    func metrics(_ style: GridStyle) -> RowMetrics {
        let font = nsFont(style.text), detail = nsFont(max(9.5, style.text - 1.5)), icon = (style.icon * zoom).rounded()
        func line(_ font: NSFont) -> CGFloat { ceil(font.ascender - font.descender + font.leading) }
        return RowMetrics(font: font, detailFont: detail, icon: icon,
            height: icon + line(font) * 2 + (style.showsDetails ? line(detail) + 1 : 0) + 18 * zoom)
    }
}

extension Font {
    /// Text that follows the interface zoom and the chosen font.
    @MainActor static func ui(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design? = nil) -> Font {
        ViewOptions.shared.font(size, weight: weight, design: design)
    }
}

/// A fixed measurement that follows the interface zoom.
@MainActor func zoomed(_ points: CGFloat) -> CGFloat { (points * ViewOptions.shared.zoom).rounded() }

/// Dates in the longest style that fits, instead of cutting off the time.
@MainActor enum DateLabel {
    enum Style: Int, CaseIterable { case full, day, short }
    private static func make(_ date: DateFormatter.Style, _ time: DateFormatter.Style, relative: Bool) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.dateStyle = date; formatter.timeStyle = time; formatter.doesRelativeDateFormatting = relative
        return formatter
    }
    private static let relative: [Style: DateFormatter] = [.full: make(.medium, .short, relative: true), .day: make(.medium, .none, relative: true), .short: make(.short, .none, relative: true)]
    private static let absolute: [Style: DateFormatter] = [.full: make(.medium, .short, relative: false), .day: make(.medium, .none, relative: false), .short: make(.short, .none, relative: false)]
    private static let widest = DateComponents(calendar: .current, year: 2028, month: 9, day: 28, hour: 22, minute: 58).date ?? .now

    static func text(_ date: Date, _ style: Style = .full) -> String {
        if date == .distantPast { return "—" }
        return (ViewOptions.shared.relativeDates ? relative : absolute)[style]!.string(from: date)
    }
    static func style(fitting width: CGFloat, font: NSFont) -> Style {
        Style.allCases.first { (absolute[$0]!.string(from: widest) as NSString).size(withAttributes: [.font: font]).width <= width } ?? .short
    }
}
