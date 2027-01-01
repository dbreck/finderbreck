"""Pure-Python catalog, presets and CSS builder for per-button Linux toolbar colors."""

# (id, label, icon_name, group)
TOOLBAR_BUTTONS = [
    ("jump", "Jump To", "edit-find-symbolic", "Header Bar"),
    ("server", "Connect to Server", "network-server-symbolic", "Header Bar"),
    ("new-folder", "New Folder", "folder-new-symbolic", "Header Bar"),
    ("convert-video", "Convert Video", "video-x-generic-symbolic", "Header Bar"),
    ("dual", "Two Panes", "view-dual-symbolic", "Header Bar"),
    ("terminal", "Terminal", "utilities-terminal-symbolic", "Header Bar"),
    ("inspector", "Inspector", "sidebar-show-right-symbolic", "Header Bar"),
    ("menu", "Menu", "open-menu-symbolic", "Header Bar"),
    ("back", "Back", "go-previous-symbolic", "Pane Bar"),
    ("forward", "Forward", "go-next-symbolic", "Pane Bar"),
    ("up", "Enclosing Folder", "go-up-symbolic", "Pane Bar"),
    ("edit-path", "Type a Path", "document-edit-symbolic", "Pane Bar"),
    ("view-list", "List View", "view-list-symbolic", "Pane Bar"),
    ("view-icons", "Icon View", "view-grid-symbolic", "Pane Bar"),
]
TOOLBAR_BUTTON_IDS = {b[0] for b in TOOLBAR_BUTTONS}

TOOLBAR_SWATCHES = [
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
    ("Slate", "#94A3B8"),
]

TOOLBAR_PRESET_COLOR_CODED = {
    "jump": "#F59E0B",
    "server": "#06B6D4",
    "new-folder": "#10B981",
    "convert-video": "#F97316",
    "dual": "#8B5CF6",
    "terminal": "#10B981",
    "inspector": "#3B82F6",
    "menu": "#94A3B8",
    "back": "#06B6D4",
    "forward": "#06B6D4",
    "up": "#14B8A6",
    "edit-path": "#E63080",
    "view-list": "#6366F1",
    "view-icons": "#8B5CF6",
}

TOOLBAR_PRESET_BY_ROLE = {
    "jump": "#F59E0B",
    "server": "#14B8A6",
    "new-folder": "#10B981",
    "convert-video": "#E63080",
    "dual": "#6366F1",
    "terminal": "#10B981",
    "inspector": "#6366F1",
    "menu": "#94A3B8",
    "back": "#3B82F6",
    "forward": "#3B82F6",
    "up": "#3B82F6",
    "edit-path": "#F59E0B",
    "view-list": "#8B5CF6",
    "view-icons": "#8B5CF6",
}


def shade(color, amount):
    """Towards white for positive amounts, black for negative."""
    return tuple(c + (1 - c) * amount if amount > 0 else c * (1 + amount) for c in color)


def css_rgba(color, alpha=1):
    return "rgba(%d,%d,%d,%g)" % (*(round(c * 255) for c in color), alpha)


def parse_hex(value):
    """Parses '#RRGGBB' into (r, g, b) floats in 0..1, or None."""
    if not isinstance(value, str):
        return None
    cleaned = value.strip().lstrip("#")
    if len(cleaned) != 6:
        return None
    try:
        n = int(cleaned, 16)
    except ValueError:
        return None
    return ((n >> 16) & 255) / 255.0, ((n >> 8) & 255) / 255.0, (n & 255) / 255.0


def contrast_with_white(rgb):
    def linear(v):
        return v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4
    lum = 0.2126 * linear(rgb[0]) + 0.7152 * linear(rgb[1]) + 0.7222 * linear(rgb[2])
    return 1.05 / (lum + 0.05)


def toolbar_css(colors, style="icon"):
    """Generates GTK 4 CSS rules for per-button toolbar colors."""
    if not isinstance(colors, dict):
        return ""
    rules = []
    for button_id, raw_hex in colors.items():
        if button_id not in TOOLBAR_BUTTON_IDS:
            continue
        rgb = parse_hex(raw_hex)
        if not rgb:
            continue
        sel = f".fb .tb-{button_id}"
        if style == "button":
            top = css_rgba(shade(rgb, .12))
            bottom = css_rgba(shade(rgb, -.14))
            ink = "#ffffff" if contrast_with_white(rgb) >= 3.2 else "#111115"
            rules.append(
                f"{sel}, {sel} > button {{ background: linear-gradient({top}, {bottom}); color: {ink}; "
                f"box-shadow: inset 0 1px rgba(255,255,255,.28), 0 1px 3px rgba(0,0,0,.4); }}"
            )
            rules.append(
                f"{sel}:checked {{ box-shadow: inset 0 0 0 2px rgba(255,255,255,.78), 0 1px 4px rgba(0,0,0,.5); }}"
            )
        else:
            fg = css_rgba(rgb)
            rules.append(f"{sel}:not(:checked), {sel} > button:not(:checked) {{ color: {fg}; }}")
    return "\n".join(rules)
