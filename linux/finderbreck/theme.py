"""Colors, folder pictures and thumbnails."""
import math
import os
from collections import OrderedDict
import cairo
from gi.repository import Adw, Gdk, GdkPixbuf, Gio, GLib, Gtk
from .background import slow, work
from .core.toolbar_colors import (
    TOOLBAR_BUTTONS,
    TOOLBAR_BUTTON_IDS,
    TOOLBAR_PRESET_BY_ROLE,
    TOOLBAR_PRESET_COLOR_CODED,
    TOOLBAR_SWATCHES,
    contrast_with_white,
    css_rgba as css,
    parse_hex,
    shade,
    toolbar_css,
)
from .settings import settings
try:
    import gi
    gi.require_version("GnomeDesktop", "4.0")
    from gi.repository import GnomeDesktop
except (ImportError, ValueError):
    GnomeDesktop = None

ACCENTS = {"Magenta": (.90, .19, .50), "Crimson": (.88, .22, .30), "Coral": (.96, .42, .33), "Amber": (.95, .65, .16), "Emerald": (.16, .74, .50),
           "Cyan": (.14, .68, .88), "Indigo": (.38, .42, .94), "Violet": (.62, .36, .94)}
_provider = Gtk.CssProvider()
_folders, _thumbs, _waiting = {}, OrderedDict(), {}


def accent():
    return ACCENTS.get(settings["accent"], ACCENTS["Magenta"])


def apply():
    manager = Adw.StyleManager.get_default()
    manager.set_color_scheme({"dark": Adw.ColorScheme.FORCE_DARK, "light": Adw.ColorScheme.FORCE_LIGHT}.get(settings["scheme"], Adw.ColorScheme.DEFAULT))
    base, dark = accent(), manager.get_dark()
    with open(os.path.join(os.path.dirname(__file__), "style.css")) as handle:
        sheet = handle.read()
    names = {"accent_top": css(shade(base, .16)), "accent_bottom": css(shade(base, -.16)), "accent": css(base), "accent_soft": css(base, .16), "accent_line": css(base, .55),
             "accent_text": css(shade(base, .3) if dark else shade(base, -.25)),
             "bg": "#1b1b1e" if dark else "#f6f5f7", "view": "#17171a" if dark else "#ffffff", "side": "#202024" if dark else "#ebeaee", "raised": "#2c2c31" if dark else "#ffffff",
             "raised_low": "#242428" if dark else "#f0eff3", "line": "rgba(0,0,0,.45)" if dark else "rgba(0,0,0,.12)", "gloss": "rgba(255,255,255,.07)" if dark else "rgba(255,255,255,.9)",
             "stripe": "rgba(255,255,255,.028)" if dark else "rgba(0,0,0,.025)", "text": "#f1f0f3" if dark else "#242329"}
    for name in sorted(names, key=len, reverse=True):
        sheet = sheet.replace("$" + name, names[name])
    extra = toolbar_css(settings["toolbar_colors"], settings["toolbar_color_style"])
    if extra:
        sheet = sheet + "\n" + extra + "\n"
    _provider.load_from_string(sheet)
    Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), _provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)
    _folders.clear()


def _shape(c, x, y, w, h, r):
    c.new_sub_path()
    for cx, cy, a in ((x + w - r, y + r, -90), (x + w - r, y + h - r, 0), (x + r, y + h - r, 90), (x + r, y + r, 180)):
        c.arc(cx, cy, r, math.radians(a), math.radians(a + 90))
    c.close_path()


def folder_texture(size=128, shared=False):
    """A glossy folder in the chosen color, like the Mac app's."""
    if (size, shared) not in _folders:
        surface, base = cairo.ImageSurface(cairo.FORMAT_ARGB32, size, size), accent()
        c = cairo.Context(surface)
        c.scale(size / 64, size / 64)
        fill = lambda y0, y1, top, bottom: (lambda g: (g.add_color_stop_rgb(0, *top), g.add_color_stop_rgb(1, *bottom), c.set_source(g)))(cairo.LinearGradient(0, y0, 0, y1))
        fill(10, 30, shade(base, -.12), shade(base, -.3))
        _shape(c, 5, 10, 25, 20, 4); c.fill()
        _shape(c, 5, 15, 54, 30, 4); c.fill()
        c.set_source_rgba(0, 0, 0, .18); _shape(c, 5, 20.4, 54, 30, 4); c.fill()
        fill(21, 54, shade(base, .3), shade(base, -.04))
        _shape(c, 5, 21.5, 54, 32.5, 4.5); c.fill()
        c.set_source_rgba(1, 1, 1, .35); c.set_line_width(1); c.move_to(9.5, 22.2); c.line_to(54.5, 22.2); c.stroke()
        if shared:
            c.set_source_rgba(1, 1, 1, .92); c.set_line_width(2.6); c.set_line_cap(cairo.LINE_CAP_ROUND)
            for a, b in (((32, 33), (32, 39)), ((22, 39), (42, 39)), ((22, 39), (22, 43)), ((42, 39), (42, 43))):
                c.move_to(*a); c.line_to(*b); c.stroke()
            for x, y in ((32, 31), (22, 44), (42, 44)):
                c.arc(x, y, 3.2, 0, 7); c.fill()
        surface.flush()
        _folders[size, shared] = Gdk.MemoryTexture.new(size, size, Gdk.MemoryFormat.B8G8R8A8_PREMULTIPLIED, GLib.Bytes.new(bytes(surface.get_data())), surface.get_stride())
    return _folders[size, shared]


_factory = GnomeDesktop.DesktopThumbnailFactory.new(GnomeDesktop.DesktopThumbnailSize.LARGE) if GnomeDesktop else None


def _make_thumbnail(uri, path, kind, modified, size, ready):
    if ready and os.path.exists(ready):
        return Gdk.Texture.new_from_filename(ready)
    if kind.startswith("image/") and "svg" not in kind and path and size < 80 << 20:
        picture = GdkPixbuf.Pixbuf.new_from_file_at_scale(path, 256, 256, True)
        return Gdk.Texture.new_for_pixbuf(picture.apply_embedded_orientation() or picture)
    if _factory and _factory.can_thumbnail(uri, kind, modified):
        found = _factory.lookup(uri, modified)
        if found:
            return Gdk.Texture.new_from_filename(found)
        picture = _factory.generate_thumbnail(uri, kind, None)
        if picture:
            _factory.save_thumbnail(picture, uri, modified, None)
            return Gdk.Texture.new_for_pixbuf(picture)
    return None


def thumbnail(item, ready):
    """Returns a picture now if there is one; otherwise calls ready(texture) when it is made, if ever."""
    if item.is_dir or item.broken or not item.type.startswith(("image/", "video/", "application/pdf", "font/")):
        return None
    if not item.file.is_native() and (item.size > 12 << 20 or not item.type.startswith("image/")):
        return None  # Too much to fetch from a server for a small picture.
    key = item.uri, item.modified
    if key in _thumbs:
        _thumbs.move_to_end(key)
        return _thumbs[key]
    if key in _waiting:
        _waiting[key].append(ready)
        return None
    _waiting[key] = [ready]
    path = item.file.get_path()

    def done(texture, _error):
        _thumbs[key] = texture
        while len(_thumbs) > 600:
            _thumbs.popitem(last=False)
        for callback in _waiting.pop(key, []):
            if texture:
                callback(texture)
    work(lambda: _make_thumbnail(item.uri, path, item.type, item.modified, item.size, item.thumb), done, slow)
    return None
