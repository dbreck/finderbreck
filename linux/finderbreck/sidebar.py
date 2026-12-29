"""Places, bookmarks, disks and servers."""
import os
from gi.repository import Gdk, Gio, GLib, Gtk, Pango
from .core import servers
from .folderview import accept_files
from .items import place_name, size_text
from .settings import settings

D = GLib.UserDirectory
BOOKMARKS = os.path.join(GLib.get_user_config_dir(), "gtk-3.0", "bookmarks")


def read_bookmarks():
    """[(uri, name or None)] from the file GNOME Files uses, so both show the same bookmarks."""
    try:
        with open(BOOKMARKS) as handle:
            lines = [line.rstrip("\n").partition(" ") for line in handle if line.strip()]
    except OSError:
        return []
    return [(uri, name or None) for uri, _, name in lines]


def write_bookmarks(marks):
    os.makedirs(os.path.dirname(BOOKMARKS), exist_ok=True)
    target = os.path.realpath(BOOKMARKS)
    with open(target + ".new", "w") as handle:
        handle.writelines(f"{uri} {name}\n" if name else uri + "\n" for uri, name in marks)
    os.replace(target + ".new", target)


def add_bookmark(uri, name=None):
    marks = read_bookmarks()
    if uri not in [u for u, _ in marks]:
        write_bookmarks(marks + [(uri, name)])


def special_places():
    home = GLib.get_home_dir()
    out = [("Home", "user-home-symbolic", home)]
    for name, icon, which in (("Desktop", "user-desktop-symbolic", D.DIRECTORY_DESKTOP), ("Documents", "folder-documents-symbolic", D.DIRECTORY_DOCUMENTS), ("Downloads", "folder-download-symbolic", D.DIRECTORY_DOWNLOAD),
                              ("Pictures", "folder-pictures-symbolic", D.DIRECTORY_PICTURES), ("Music", "folder-music-symbolic", D.DIRECTORY_MUSIC), ("Videos", "folder-videos-symbolic", D.DIRECTORY_VIDEOS)):
        path = GLib.get_user_special_dir(which)
        if path and path != home and os.path.isdir(path):
            out.append((name, icon, path))
    return [(name, icon, Gio.File.new_for_path(path)) for name, icon, path in out]


class Sidebar(Gtk.ScrolledWindow):
    def __init__(self, window):
        super().__init__(css_classes=["side"], hscrollbar_policy=Gtk.PolicyType.NEVER)
        self.window, self._soon = window, 0
        self.list = Gtk.ListBox(selection_mode=Gtk.SelectionMode.SINGLE)
        self.list.connect("row-activated", lambda _l, row: row.action())
        self.set_child(self.list)
        self.volumes = Gio.VolumeMonitor.get()
        for signal in ("mount-added", "mount-removed", "mount-changed", "volume-added", "volume-removed", "volume-changed"):
            self.volumes.connect(signal, lambda *_: self.refresh_soon())
        self.watch = Gio.File.new_for_path(BOOKMARKS).monitor_file(Gio.FileMonitorFlags.NONE, None)
        self.watch.connect("changed", lambda *_: self.refresh_soon())
        self.refresh()

    def refresh_soon(self):
        if not self._soon:
            def now():
                self._soon = 0
                self.refresh()
            self._soon = GLib.timeout_add(150, now)

    def refresh(self):
        self.list.remove_all()
        for name, icon, file in special_places():
            self._place(name, icon, file)
        self._place("Trash", "user-trash-symbolic", Gio.File.new_for_uri("trash:///"))
        marks = read_bookmarks()
        if marks:
            self._head("Bookmarks")
            for uri, name in marks:
                file = Gio.File.new_for_uri(uri)
                self._place(name or place_name(file), "folder-symbolic" if file.is_native() else "folder-remote-symbolic", file, menu=[("Remove Bookmark", lambda u=uri: write_bookmarks([m for m in read_bookmarks() if m[0] != u]))])
        self._head("Disks and Servers")
        self._place("Computer", "drive-harddisk-symbolic", Gio.File.new_for_uri("file:///"), detail=self._free("/"))
        seen = {"file:///"}
        for mount in self.volumes.get_mounts():
            root = mount.get_default_location()
            if mount.is_shadowed() or root.get_uri() in seen:
                continue
            seen.add(root.get_uri())
            local = root.is_native()
            eject = (lambda m=mount: self.window.eject(m)) if mount.can_unmount() or mount.can_eject() else None
            name = servers.display(root.get_uri()) if not local and root.get_uri().startswith(("smb:", "sftp:", "nfs:", "ftp")) else mount.get_name()
            menu = [] if local else [("Add to Bookmarks", lambda r=root, n=name: add_bookmark(r.get_uri(), n))]
            self._place(name, "drive-removable-media-symbolic" if local else "network-server-symbolic", root, eject=eject, detail=self._free(root.get_path()) if local else "", menu=menu)
        for volume in self.volumes.get_volumes():
            if volume.get_mount() is None and volume.can_mount():
                self._row(volume.get_name(), "drive-removable-media-symbolic", lambda v=volume: self.window.mount_volume(v), dim=True)
        self._place("Network", "network-workgroup-symbolic", Gio.File.new_for_uri("network:///"))
        self._row("Connect to Server…", "list-add-symbolic", lambda: self.window.activate_action("win.connect", None))
        self.mark()

    @staticmethod
    def _free(path):
        try:
            info = os.statvfs(path)
            return f"{size_text(info.f_bavail * info.f_frsize)} free of {size_text(info.f_blocks * info.f_frsize)}"
        except (OSError, TypeError):
            return ""

    def _head(self, text):
        row = Gtk.ListBoxRow(child=Gtk.Label(label=text, xalign=0, css_classes=["head"]), selectable=False, activatable=False, focusable=False)
        row.uri = None
        self.list.append(row)

    def _row(self, name, icon, action, file=None, eject=None, detail="", menu=(), dim=False):
        box = Gtk.Box(spacing=9)
        box.append(Gtk.Image(icon_name=icon, css_classes=["place"]))
        box.append(Gtk.Label(label=name, xalign=0, hexpand=True, ellipsize=Pango.EllipsizeMode.END, css_classes=["dim"] if dim else []))
        row = Gtk.ListBoxRow(child=box, tooltip_text=detail or (file.get_parse_name() if file else None), selectable=file is not None)
        row.action, row.uri = action, file.get_uri() if file else None
        if eject:
            button = Gtk.Button(icon_name="media-eject-symbolic", tooltip_text="Eject", css_classes=["flat"], valign=Gtk.Align.CENTER)
            button.connect("clicked", lambda *_: eject())
            box.append(button)
        if file:
            click = Gtk.GestureClick(button=3)
            click.connect("pressed", lambda _g, _n, x, y: self._menu(row, file, [*menu, *([("Eject", eject)] if eject else [])], x, y))
            row.add_controller(click)
            middle = Gtk.GestureClick(button=2)
            middle.connect("pressed", lambda *_: self.window.open_tab(file, False))
            row.add_controller(middle)
            accept_files(row, lambda: file, self.window)
        self.list.append(row)

    def _place(self, name, icon, file, **more):
        self._row(name, icon, lambda: self.window.view.go(file) or self.window.view.take_focus(), file, **more)

    def _menu(self, row, file, extra, x, y):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        over = Gtk.Popover(child=box, has_arrow=False, pointing_to=self._spot(x, y), halign=Gtk.Align.START, css_classes=["menu"])
        over.set_parent(row)
        over.connect("closed", lambda p: GLib.idle_add(lambda: p.unparent() and False))
        for text, action in [("Open in New Tab", lambda: self.window.open_tab(file)), ("Open in Other Pane", lambda: self.window.open_in_other_pane(file)), *extra]:
            button = Gtk.Button(css_classes=["flat"], child=Gtk.Label(label=text, xalign=0))
            button.connect("clicked", lambda _b, a=action: (over.popdown(), a()))
            box.append(button)
        over.popup()

    @staticmethod
    def _spot(x, y):
        spot = Gdk.Rectangle()
        spot.x, spot.y, spot.width, spot.height = int(x), int(y), 1, 1
        return spot

    def mark(self):
        """Highlights where the window is, or the closest place above it on a server or disk."""
        if not self.window.view:
            return
        here, row, n = self.window.view.folder.get_uri(), None, 0
        while found := self.list.get_row_at_index(n):
            if found.uri == here:
                row = found
                break
            n += 1
        self.list.select_row(row) if row else self.list.unselect_all()
