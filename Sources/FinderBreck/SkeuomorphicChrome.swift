import SwiftUI
import AppKit

/// Physical folder tab silhouette: smooth rounded top corners with concave outward fillets
/// at the bottom-left and bottom-right so the active tab merges seamlessly into the deck below.
struct PhysicalTabShape: Shape {
    var topRadius: CGFloat = 8
    var flare: CGFloat = 7

    func path(in rect: CGRect) -> Path {
        let f = min(flare, rect.width * 0.2, rect.height * 0.45)
        let r = min(topRadius, (rect.width - f * 2) * 0.4, rect.height - f)
        var p = Path()

        // Start at bottom-left flare tip
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        // Concave bottom-left fillet curving up into left wall
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + f, y: rect.maxY - f),
            control: CGPoint(x: rect.minX + f, y: rect.maxY)
        )
        // Left vertical edge up to top-left corner
        p.addLine(to: CGPoint(x: rect.minX + f, y: rect.minY + r))
        // Top-left rounded shoulder
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + f + r, y: rect.minY),
            control: CGPoint(x: rect.minX + f, y: rect.minY)
        )
        // Top crown
        p.addLine(to: CGPoint(x: rect.maxX - f - r, y: rect.minY))
        // Top-right rounded shoulder
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX - f, y: rect.minY + r),
            control: CGPoint(x: rect.maxX - f, y: rect.minY)
        )
        // Right vertical edge down to bottom-right fillet
        p.addLine(to: CGPoint(x: rect.maxX - f, y: rect.maxY - f))
        // Concave bottom-right fillet curving out to bottom-right tip
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY),
            control: CGPoint(x: rect.maxX - f, y: rect.maxY)
        )
        p.closeSubpath()
        return p
    }
}

/// Top-edge rim path for the physical folder tab (strokes only the left/top/right silhouette,
/// leaving the bottom completely open so the tab merges seamlessly into the deck).
struct PhysicalTabTopRim: Shape {
    var topRadius: CGFloat = 8
    var flare: CGFloat = 7

    func path(in rect: CGRect) -> Path {
        let f = min(flare, rect.width * 0.2, rect.height * 0.45)
        let r = min(topRadius, (rect.width - f * 2) * 0.4, rect.height - f)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY - 0.5))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + f, y: rect.maxY - f),
            control: CGPoint(x: rect.minX + f, y: rect.maxY - 0.5)
        )
        p.addLine(to: CGPoint(x: rect.minX + f, y: rect.minY + r))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + f + r, y: rect.minY + 0.5),
            control: CGPoint(x: rect.minX + f, y: rect.minY + 0.5)
        )
        p.addLine(to: CGPoint(x: rect.maxX - f - r, y: rect.minY + 0.5))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX - f, y: rect.minY + r),
            control: CGPoint(x: rect.maxX - f, y: rect.minY + 0.5)
        )
        p.addLine(to: CGPoint(x: rect.maxX - f, y: rect.maxY - f))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY - 0.5),
            control: CGPoint(x: rect.maxX - f, y: rect.maxY - 0.5)
        )
        return p
    }
}

/// Material color tokens tuned for precision anodized-dark and brushed-silver-light hardware chrome.
enum SkeuoTokens {
    static func troughTop(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.065, green: 0.067, blue: 0.075) : Color(red: 0.78, green: 0.80, blue: 0.84)
    }
    static func troughBottom(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.095, green: 0.098, blue: 0.110) : Color(red: 0.84, green: 0.86, blue: 0.89)
    }
    static func deckTop(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.155, green: 0.160, blue: 0.175) : Color(red: 0.96, green: 0.97, blue: 0.985)
    }
    static func deckBottom(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.125, green: 0.130, blue: 0.142) : Color(red: 0.90, green: 0.92, blue: 0.95)
    }
    static func inactiveTabTop(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.122, green: 0.126, blue: 0.138) : Color(red: 0.88, green: 0.90, blue: 0.93)
    }
    static func inactiveTabBottom(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.098, green: 0.102, blue: 0.114) : Color(red: 0.83, green: 0.85, blue: 0.89)
    }
    static func raisedTop(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.21, green: 0.215, blue: 0.232) : Color(red: 0.99, green: 0.995, blue: 1.0)
    }
    static func raisedBottom(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.15, green: 0.155, blue: 0.17) : Color(red: 0.87, green: 0.89, blue: 0.93)
    }
    static func wellTop(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.08, green: 0.084, blue: 0.094) : Color(red: 0.84, green: 0.86, blue: 0.90)
    }
    static func wellBottom(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.11, green: 0.115, blue: 0.128) : Color(red: 0.92, green: 0.94, blue: 0.96)
    }
    static func sidebarChassis(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.092, green: 0.095, blue: 0.106) : Color(red: 0.89, green: 0.91, blue: 0.94)
    }
    static func topSpecular(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.16) : Color.white.opacity(0.88)
    }
    static func bottomSeam(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.black.opacity(0.65) : Color(red: 0.45, green: 0.50, blue: 0.60).opacity(0.35)
    }
}

/// Tactile raised hardware surface (buttons, pills, caps, bookmark chips).
struct SkeuoRaisedModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var cornerRadius: CGFloat = 6
    var pressed: Bool = false

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: pressed
                                ? [SkeuoTokens.wellTop(scheme), SkeuoTokens.wellBottom(scheme)]
                                : [SkeuoTokens.raisedTop(scheme), SkeuoTokens.raisedBottom(scheme)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: pressed
                                        ? [SkeuoTokens.bottomSeam(scheme), SkeuoTokens.topSpecular(scheme)]
                                        : [SkeuoTokens.topSpecular(scheme), Color.white.opacity(scheme == .dark ? 0.04 : 0.2), SkeuoTokens.bottomSeam(scheme)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                    }
                    .shadow(color: Color.black.opacity(pressed ? 0.0 : (scheme == .dark ? 0.45 : 0.14)), radius: 2.5, x: 0, y: 1.2)
            }
    }
}

/// Carved recessed well (filter input, switch housing, swatch tray).
struct SkeuoRecessedModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var cornerRadius: CGFloat = 7

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [SkeuoTokens.wellTop(scheme), SkeuoTokens.wellBottom(scheme)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay {
                        // Top carved inner shadow
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .stroke(Color.black.opacity(scheme == .dark ? 0.65 : 0.22), lineWidth: 1.5)
                            .blur(radius: 1.2)
                            .offset(y: 1)
                            .mask(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    }
                    .overlay {
                        // Crisp reflective bottom lip
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [SkeuoTokens.bottomSeam(scheme), Color.clear, SkeuoTokens.topSpecular(scheme).opacity(0.7)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                    }
            }
    }
}

/// Lit anodized accent cap (active sidebar favorite, active breadcrumb, primary tactile pill).
struct SkeuoAccentCapModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let accent: Color
    var cornerRadius: CGFloat = 6

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [accent.opacity(0.98), accent.opacity(0.76)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay {
                        // Subtle top specular sheen
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.24), Color.clear],
                                    startPoint: .top,
                                    endPoint: .center
                                )
                            )
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.38), Color.black.opacity(0.32)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                    }
                    .shadow(color: accent.opacity(scheme == .dark ? 0.35 : 0.22), radius: 4, x: 0, y: 1.5)
                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.45 : 0.16), radius: 2, x: 0, y: 1)
            }
    }
}

/// Mechanical keycap look for keyboard shortcut badges like `⌘K`.
struct SkeuoKeycapModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background {
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [SkeuoTokens.raisedTop(scheme), SkeuoTokens.raisedBottom(scheme)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [SkeuoTokens.topSpecular(scheme), SkeuoTokens.bottomSeam(scheme)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                    }
                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.65 : 0.25), radius: 0.5, x: 0, y: 1.5)
            }
    }
}

extension View {
    func skeuoRaised(cornerRadius: CGFloat = 6, pressed: Bool = false) -> some View {
        modifier(SkeuoRaisedModifier(cornerRadius: cornerRadius, pressed: pressed))
    }
    func skeuoRecessed(cornerRadius: CGFloat = 7) -> some View {
        modifier(SkeuoRecessedModifier(cornerRadius: cornerRadius))
    }
    func skeuoAccentCap(_ accent: Color, cornerRadius: CGFloat = 6) -> some View {
        modifier(SkeuoAccentCapModifier(accent: accent, cornerRadius: cornerRadius))
    }
    func skeuoKeycap() -> some View {
        modifier(SkeuoKeycapModifier())
    }
}

struct SidebarRowHighlight: ViewModifier {
    let isActive: Bool
    let accent: Color
    func body(content: Content) -> some View {
        if isActive {
            content.skeuoAccentCap(accent, cornerRadius: 6)
        } else {
            content
        }
    }
}

struct BreadcrumbCapStyle: ViewModifier {
    let isLast: Bool
    let accent: Color
    func body(content: Content) -> some View {
        if isLast {
            content.skeuoAccentCap(accent, cornerRadius: 5.5)
        } else {
            content.skeuoRaised(cornerRadius: 5.5)
        }
    }
}

/// Tactile machined Back / Forward rocker control.
struct SkeuoNavRocker: View {
    let canGoBack: Bool
    let canGoForward: Bool
    let onBack: () -> Void
    let onForward: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.ui(10, weight: .bold))
                    .foregroundStyle(canGoBack ? .primary : .tertiary)
                    .frame(width: zoomed(24), height: zoomed(22))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canGoBack)
            .help("Back (⌘[)")

            Rectangle()
                .fill(SkeuoTokens.bottomSeam(scheme))
                .frame(width: 1, height: zoomed(14))

            Button(action: onForward) {
                Image(systemName: "chevron.right")
                    .font(.ui(10, weight: .bold))
                    .foregroundStyle(canGoForward ? .primary : .tertiary)
                    .frame(width: zoomed(24), height: zoomed(22))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canGoForward)
            .help("Forward (⌘])")
        }
        .skeuoRaised(cornerRadius: 6)
    }
}

/// Tactile physical recessed switch housing for Icons / List / Columns view switching.
struct SkeuoViewSwitcher: View {
    @Binding var selection: BrowserViewMode
    let accent: Color
    var onSelect: (() -> Void)? = nil

    private static let modes: [(BrowserViewMode, String, String)] = [
        (.icons, "square.grid.2x2", "Icons (⌘1)"),
        (.list, "list.bullet", "List (⌘2)"),
        (.columns, "rectangle.split.3x1", "Columns (⌘3)")
    ]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Self.modes, id: \.0) { mode, symbol, helpText in
                let isSelected = selection == mode
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        selection = mode
                    }
                    onSelect?()
                } label: {
                    Image(systemName: symbol)
                        .font(.ui(11, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? .white : .secondary)
                        .shadow(color: isSelected ? .black.opacity(0.4) : .clear, radius: 0.5, y: -0.5)
                        .frame(width: zoomed(28), height: zoomed(20))
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                    .fill(LinearGradient(colors: [accent.opacity(0.95), accent.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                            .strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .black.opacity(0.3)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                                    }
                                    .shadow(color: .black.opacity(0.4), radius: 1.5, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(helpText)
            }
        }
        .padding(2)
        .skeuoRecessed(cornerRadius: 6.5)
    }
}

/// Glowing hardware status LED indicator.
struct SkeuoStatusLED: View {
    let color: Color
    var body: some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.35))
                .frame(width: 11, height: 11)
                .blur(radius: 1.5)
            Circle()
                .fill(
                    RadialGradient(
                        colors: [.white.opacity(0.85), color, color.opacity(0.7)],
                        center: UnitPoint(x: 0.35, y: 0.3),
                        startRadius: 0.3,
                        endRadius: 4
                    )
                )
                .frame(width: 6.5, height: 6.5)
                .overlay(Circle().stroke(.black.opacity(0.45), lineWidth: 0.5))
        }
    }
}
