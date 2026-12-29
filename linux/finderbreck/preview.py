"""Quick Look: press Space on a file. Arrow keys move to the next one, Space or Escape closes."""
import gi
from gi.repository import Adw, Gdk, GdkPixbuf, Gio, GLib, Gtk
from . import theme
from .background import work
from .core import ops
from .inspector import is_text
from .items import size_text
gi.require_version("GtkSource", "5")
from gi.repository import GtkSource
try:
    gi.require_version("Poppler", "0.18")
    from gi.repository import Poppler
except (ImportError, ValueError):
    Poppler = None

LIMIT = 2 << 20


class QuickLook(Adw.Window):
    def __init__(self, window):
        super().__init__(transient_for=window, default_width=860, default_height=640, title="Quick Look")
        self.add_css_class("fb")
        self.add_css_class("quick")
        self.window, self.token, self.item = window, 0, None
        self.title = Adw.WindowTitle()
        header = Adw.HeaderBar(title_widget=self.title)
        open_button = Gtk.Button(label="Open", tooltip_text="Open in its usual app (Enter)")
        open_button.connect("clicked", lambda *_: self._open())
        header.pack_start(open_button)
        bar = Adw.ToolbarView()
        bar.add_top_bar(header)
        self.holder = Adw.Bin(vexpand=True, hexpand=True)
        bar.set_content(self.holder)
        self.set_content(bar)
        keys = Gtk.EventControllerKey(propagation_phase=Gtk.PropagationPhase.CAPTURE)
        keys.connect("key-pressed", self._key)
        self.add_controller(keys)

    def _open(self):
        item = self.item
        self.close()
        self.window.open_items([item])

    def _key(self, _controller, key, _code, state):
        if state & Gdk.ModifierType.CONTROL_MASK:
            return False
        if key in (Gdk.KEY_space, Gdk.KEY_Escape):
            self.close()
        elif key in (Gdk.KEY_Right, Gdk.KEY_Left) or key in (Gdk.KEY_Down, Gdk.KEY_Up) and not isinstance(self.holder.get_child(), Gtk.ScrolledWindow):
            self.window.view.step(1 if key in (Gdk.KEY_Right, Gdk.KEY_Down) else -1)
        elif key == Gdk.KEY_Return:
            self._open()
        else:
            return False
        return True

    def show_item(self, item):
        if item is None or self.item and item.uri == self.item.uri and item.modified == self.item.modified:
            return
        if isinstance(child := self.holder.get_child(), Gtk.Video):
            child.set_media_stream(None)
        self.item, self.token = item, self.token + 1
        token = self.token
        self.title.set_title(item.display)
        self.title.set_subtitle(item.kind if item.is_dir else f"{item.kind}, {size_text(item.size)}")
        path = item.file.get_path()
        done = lambda make: lambda result, error: token == self.token and (self._plain(item, ops.explain(error)) if error else make(result))
        if item.type.startswith("image/") and path:
            self._busy()
            work(lambda: self._picture(path), done(lambda t: self.holder.set_child(Gtk.Picture(paintable=t, content_fit=Gtk.ContentFit.SCALE_DOWN))))
        elif item.type == "application/pdf" and Poppler and path:
            self._busy()
            work(lambda: self._pages(path, token), done(self._pdf))
        elif item.type.startswith(("video/", "audio/")):
            self.holder.set_child(Gtk.Video(file=item.file, autoplay=True, vexpand=True))
        elif is_text(item) or item.size == 0 and not item.is_dir:
            self._busy()
            work(lambda: self._read(item), done(lambda text: self._text(item, text)))
        else:
            self._plain(item)

    def _busy(self):
        self.holder.set_child(Adw.Spinner(width_request=36, height_request=36, halign=Gtk.Align.CENTER, valign=Gtk.Align.CENTER))

    @staticmethod
    def _picture(path):
        picture = GdkPixbuf.Pixbuf.new_from_file_at_scale(path, 2400, 2400, True) if GdkPixbuf.Pixbuf.get_file_info(path)[1] > 2400 or path.lower().endswith(".svg") else GdkPixbuf.Pixbuf.new_from_file(path)
        return Gdk.Texture.new_for_pixbuf(picture.apply_embedded_orientation() or picture)

    def _pages(self, path, token):
        import cairo
        document, out = Poppler.Document.new_from_file(GLib.filename_to_uri(path, None), None), []
        for number in range(min(document.get_n_pages(), 40)):
            if token != self.token:
                return out
            page = document.get_page(number)
            width, height = page.get_size()
            scale = 1500 / width
            surface = cairo.ImageSurface(cairo.FORMAT_ARGB32, 1500, int(height * scale))
            context = cairo.Context(surface)
            context.set_source_rgb(1, 1, 1)
            context.paint()
            context.scale(scale, scale)
            page.render(context)
            surface.flush()
            out.append(Gdk.MemoryTexture.new(surface.get_width(), surface.get_height(), Gdk.MemoryFormat.B8G8R8A8_PREMULTIPLIED, GLib.Bytes.new(bytes(surface.get_data())), surface.get_stride()))
        return out

    def _pdf(self, pages):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        for page in pages:
            box.append(Gtk.Picture(paintable=page, content_fit=Gtk.ContentFit.CONTAIN, css_classes=["page"], width_request=640, height_request=int(700 * page.get_height() / page.get_width())))
        self.holder.set_child(Gtk.ScrolledWindow(child=box))

    @staticmethod
    def _read(item):
        stream, data = item.file.read(None), b""
        try:
            while len(data) < LIMIT and (chunk := stream.read_bytes(1 << 16, None).get_data()):
                data += chunk
        finally:
            stream.close(None)
        return data

    def _text(self, item, data):
        if b"\0" in data[:4096]:
            self._plain(item)
            return
        buffer = GtkSource.Buffer(text=data.decode("utf-8", "replace") + ("\n\n… only the first 2 MB is shown" if len(data) >= LIMIT else ""))
        buffer.set_language(GtkSource.LanguageManager.get_default().guess_language(item.name, item.type))
        buffer.set_style_scheme(GtkSource.StyleSchemeManager.get_default().get_scheme("Adwaita-dark" if Adw.StyleManager.get_default().get_dark() else "Adwaita"))
        buffer.place_cursor(buffer.get_start_iter())
        view = GtkSource.View(buffer=buffer, editable=False, monospace=True, cursor_visible=False, show_line_numbers=True, wrap_mode=Gtk.WrapMode.WORD_CHAR)
        self.holder.set_child(Gtk.ScrolledWindow(child=view))

    def _plain(self, item, problem=None):
        page = Adw.StatusPage(title=GLib.markup_escape_text(item.display), description=GLib.markup_escape_text(problem or item.kind + ("" if item.is_dir else f", {size_text(item.size)}")))
        if item.is_dir:
            page.set_paintable(theme.folder_texture(128))
        else:
            page.set_icon_name("text-x-generic-symbolic")
        self.holder.set_child(page)
