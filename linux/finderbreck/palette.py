"""Jump To (Ctrl+K): commands, places, recent folders, typed paths and servers in one box."""
import os
from gi.repository import Adw, Gdk, Gio, GLib, Gtk, Pango
from .core import servers
from .items import place_name
from .settings import settings
from .sidebar import read_bookmarks, special_places


class Palette(Adw.Dialog):
    def __init__(self, window, commands):
        super().__init__(content_width=580, content_height=430, title="Jump To")
        self.add_css_class("palette")
        self.add_css_class("fb")
        self.window, self.commands = window, commands
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6, margin_top=12, margin_bottom=8)
        self.entry = Gtk.Entry(placeholder_text="Jump to a folder, server or command", margin_start=12, margin_end=12, primary_icon_name="edit-find-symbolic")
        self.entry.connect("changed", lambda *_: self.fill())
        self.entry.connect("activate", lambda *_: self.choose(self.list.get_selected_row()))
        keys = Gtk.EventControllerKey(propagation_phase=Gtk.PropagationPhase.CAPTURE)
        keys.connect("key-pressed", self._key)
        self.entry.add_controller(keys)
        self.list = Gtk.ListBox(selection_mode=Gtk.SelectionMode.BROWSE)
        self.list.connect("row-activated", lambda _l, row: self.choose(row))
        self.scroller = Gtk.ScrolledWindow(child=self.list, vexpand=True)
        box.append(self.entry)
        box.append(self.scroller)
        self.set_child(box)
        self.set_focus(self.entry)
        self.places = [(name, icon, file) for name, icon, file in special_places()]
        self.places += [(name or place_name(Gio.File.new_for_uri(uri)), "user-bookmarks-symbolic", Gio.File.new_for_uri(uri)) for uri, name in read_bookmarks()]
        self.places += [("Trash", "user-trash-symbolic", Gio.File.new_for_uri("trash:///")), ("Computer", "drive-harddisk-symbolic", Gio.File.new_for_uri("file:///")), ("Network", "network-workgroup-symbolic", Gio.File.new_for_uri("network:///"))]
        known = {file.get_uri() for _, _, file in self.places}
        self.places += [(place_name(Gio.File.new_for_uri(u)), "document-open-recent-symbolic", Gio.File.new_for_uri(u)) for u in settings["recents"] if u not in known]
        self.places += [(servers.display(u), "network-server-symbolic", Gio.File.new_for_uri(u)) for u in settings["servers"] if u not in known]
        self.fill()

    def _key(self, _controller, key, *_):
        if key not in (Gdk.KEY_Down, Gdk.KEY_Up):
            return False
        row = self.list.get_selected_row()
        found = self.list.get_row_at_index((row.get_index() if row else -1) + (1 if key == Gdk.KEY_Down else -1))
        if found:
            self.list.select_row(found)
            spot = found.compute_bounds(self.list)[1]
            view = self.scroller.get_vadjustment()
            view.clamp_page(spot.get_y() - 6, spot.get_y() + spot.get_height() + 6)
        return True

    def fill(self):
        self.list.remove_all()
        text = self.entry.get_text().strip()
        words, found = text.lower().split(), []
        if servers.is_address(text):
            found.append(("Connect to " + text, "network-server-symbolic", "", lambda: self.window.go_to_text(text)))
        elif text.startswith(("/", "~")):
            path = os.path.expanduser(text)
            folder, start = os.path.split(path)
            try:
                names = sorted((e.name for e in os.scandir(folder or "/") if e.is_dir() and e.name.lower().startswith(start.lower()) and (start.startswith(".") or not e.name.startswith("."))), key=str.lower)
            except OSError:
                names = []
            if os.path.isdir(path):
                found.append((path, "folder-symbolic", "", lambda: self.window.go_to_text(path)))
            for name in names[:30]:
                full = os.path.join(folder, name)
                found.append((full, "folder-symbolic", "", lambda f=full: self.window.go_to_text(f)))
        else:
            matches = lambda *fields: all(any(w in f.lower() for f in fields) for w in words)
            found += [(name, icon, file.get_parse_name(), lambda f=file: self.window.view.go(f)) for name, icon, file in self.places if matches(name, file.get_parse_name())]
            found += [(name, "system-run-symbolic", keys, lambda a=action: self.window.activate_action(a, None)) for name, action, keys in self.commands if matches(name)]
            found.sort(key=lambda f: bool(words) and not f[0].lower().startswith(text.lower()))
        for name, icon, detail, action in found[:80]:
            row = Gtk.Box(spacing=11)
            row.append(Gtk.Image(icon_name=icon))
            row.append(Gtk.Label(label=name, xalign=0, hexpand=True, ellipsize=Pango.EllipsizeMode.MIDDLE))
            if detail:
                row.append(Gtk.Label(label=detail, css_classes=["keycap"], ellipsize=Pango.EllipsizeMode.START, max_width_chars=34))
            line = Gtk.ListBoxRow(child=row)
            line.action = action
            self.list.append(line)
        self.list.select_row(self.list.get_row_at_index(0))

    def choose(self, row):
        if row:
            self.close()
            GLib.idle_add(lambda: row.action() and False)
