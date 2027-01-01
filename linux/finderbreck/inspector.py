"""Details of what is selected."""
import grp
import os
import pwd
import stat
from gi.repository import Gdk, GdkPixbuf, Gio, GLib, Gtk, Pango
from . import theme
from .background import work
from .core import paths, video
from .items import copy_text, date_text, is_local, size_text, where

TEXT = ("text/", "application/json", "application/xml", "application/x-shellscript", "application/javascript", "application/x-yaml", "application/toml", "application/sql", "application/x-php")


def is_text(item):
    return not item.is_dir and (item.type.startswith(TEXT) or Gio.content_type_is_a(item.type, "text/plain")) and "svg" not in item.type


def owner(file):
    info = os.lstat(file.get_path())
    try:
        user = pwd.getpwuid(info.st_uid).pw_name
    except KeyError:
        user = str(info.st_uid)
    try:
        group = grp.getgrgid(info.st_gid).gr_name
    except KeyError:
        group = str(info.st_gid)
    return f"{user} : {group}"


def folder_size(path, stop):
    total = count = 0
    for folder, folders, files in os.walk(path, onerror=lambda _e: None):
        for name in files:
            if stop():
                return None
            try:
                total += os.lstat(os.path.join(folder, name)).st_size
                count += 1
            except OSError:
                pass
        count += len(folders)
    return total, count


class Inspector(Gtk.ScrolledWindow):
    def __init__(self, window):
        super().__init__(css_classes=["side"], hscrollbar_policy=Gtk.PolicyType.NEVER)
        self.window, self.token, self.shown = window, 0, None
        self.box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=9, css_classes=["inspector"])
        self.set_child(self.box)

    def show(self, items):
        key = [i.uri + str(i.modified) + str(i.mode) for i in items]
        if key == self.shown:
            return
        self.shown = key
        self.token += 1
        token = self.token
        while child := self.box.get_first_child():
            self.box.remove(child)
        if not items:
            self.box.append(Gtk.Image(icon_name="document-properties-symbolic", pixel_size=46, css_classes=["ghost"], margin_top=70))
            self.box.append(Gtk.Label(label="Select a file", css_classes=["title"]))
            self.box.append(Gtk.Label(label="A preview and its details appear here.", wrap=True, justify=Gtk.Justification.CENTER, css_classes=["dim"]))
            return
        if len(items) > 1:
            self.box.append(Gtk.Image(paintable=theme.folder_texture(128), pixel_size=84, margin_top=18))
            self.box.append(Gtk.Label(label=f"{len(items)} items", css_classes=["title"]))
            folders = sum(i.is_dir for i in items)
            self._line("Files", str(len(items) - folders))
            self._line("Folders", str(folders))
            self._line("Size of files", size_text(sum(i.size for i in items if not i.is_dir)))
            return
        item = items[0]
        self._preview(item, token)
        self.box.append(Gtk.Label(label=item.display, wrap=True, wrap_mode=Pango.WrapMode.WORD_CHAR, justify=Gtk.Justification.CENTER, selectable=True, css_classes=["title"], can_focus=False))
        self._line("Kind", item.kind)
        size = self._line("Size", "—" if item.is_dir else size_text(item.size) + (f" ({item.size:,} bytes)" if item.size >= 1000 else ""))
        if item.is_dir and is_local(item.file) and not item.link:
            size.set_text("Adding up…")
            # Waits a moment, so moving through a list with the arrow keys doesn't measure every folder passed.
            GLib.timeout_add(350, lambda: (token == self.token and work(lambda: folder_size(item.file.get_path(), lambda: token != self.token), lambda r, _e: token == self.token and r and size.set_text(
                f"{size_text(r[0])}, {r[1]:,} item{'' if r[1] == 1 else 's'}"))) and False)
        if item.type.startswith("image/") and item.file.get_path():
            work(lambda: GdkPixbuf.Pixbuf.get_file_info(item.file.get_path()), lambda r, _e: token == self.token and r and r[0] and self._line("Dimensions", f"{r[1]} × {r[2]}", after=size.get_parent()))
        elif not item.is_dir and is_local(item.file) and video.is_video(item.name) and item.file.get_path():
            def show_video(info, _e):
                if token != self.token or not info:
                    return
                w, h, dur = info
                parts = []
                if w and h:
                    parts.append(f"{w} × {h}")
                if dur:
                    parts.append(video.format_duration(dur))
                if parts:
                    self._line("Video", " · ".join(parts), after=size.get_parent())
            work(lambda: video.probe(item.file.get_path()), show_video)
        self._line("Modified", date_text(item.modified, True))
        if item.link:
            self._line("Links to", item.link)
        if item.original:
            self._line("Came from", item.original)
        if is_local(item.file) and not item.original:
            try:
                self._line("Owner", owner(item.file))
                self._line("Permissions", stat.filemode(item.mode) + f"  ({item.mode & 0o7777:o})")
            except OSError:
                pass
        if not item.uri.startswith("trash:"):
            self._line("Where", where(item.file.get_parent() or item.file).rstrip("/") or "/")
        self._copy(item)
        if not item.is_dir and is_local(item.file) and video.is_video(item.name):
            btn = Gtk.Button(label="Convert Video…", css_classes=["tool"], margin_top=2)
            btn.connect("clicked", lambda *_: self.window.convert_video([item]))
            self.box.append(btn)

    def _line(self, key, value, after=None):
        row = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        row.append(Gtk.Label(label=key, xalign=0, css_classes=["key"]))
        text = Gtk.Label(label=value, xalign=0, wrap=True, wrap_mode=Pango.WrapMode.WORD_CHAR, selectable=True, can_focus=False, css_classes=["value"])
        row.append(text)
        if after:
            self.box.insert_child_after(row, after)
        else:
            self.box.append(row)
        return text

    def _copy(self, item):
        menu = Gio.Menu()
        for key, name in paths.FORMATS:
            entry = Gio.MenuItem.new(name, None)
            entry.set_action_and_target_value("win.copy-path", GLib.Variant("s", key))
            menu.append_item(entry)
        self.box.append(Gtk.MenuButton(label="Copy Path As", menu_model=menu, css_classes=["wide"], margin_top=6))

    def _preview(self, item, token):
        frame = Gtk.Box(halign=Gtk.Align.CENTER, margin_top=6, margin_bottom=4)
        self.box.append(frame)
        icon = Gtk.Image(pixel_size=96)
        if item.is_dir:
            icon.set_from_paintable(theme.folder_texture(128, item.kind == "Shared Folder"))
        elif item.icon:
            icon.set_from_gicon(item.icon)
        frame.append(icon)

        def picture(texture):
            if token != self.token:
                return
            frame.remove(frame.get_first_child())
            wide = texture.get_width() / max(1, texture.get_height())
            width = min(236, int(200 * wide))
            view = Gtk.Picture(paintable=texture, content_fit=Gtk.ContentFit.CONTAIN, width_request=width, height_request=int(width / wide), css_classes=["thumb"], can_shrink=True)
            frame.append(view)
        texture = theme.thumbnail(item, picture)
        if texture:
            picture(texture)
        elif is_text(item) and (is_local(item.file) or item.size < 1 << 20):
            def read():
                stream = item.file.read(None)
                try:
                    return stream.read_bytes(2400, None).get_data()
                finally:
                    stream.close(None)

            def text(data, _error):
                if token == self.token and data and b"\0" not in data:
                    frame.remove(frame.get_first_child())
                    lines = data.decode("utf-8", "replace").splitlines()[:16]
                    label = Gtk.Label(label="\n".join(line[:60] for line in lines), xalign=0, yalign=0, ellipsize=Pango.EllipsizeMode.END, width_chars=34, max_width_chars=34)
                    holder = Gtk.Box(css_classes=["peek"])
                    holder.append(label)
                    frame.append(holder)
            work(read, text)
