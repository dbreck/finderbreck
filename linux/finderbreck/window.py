"""The main window: two panes, sidebar, inspector, terminal, and everything the menus do."""
import os
import threading
from gi.repository import Adw, Gdk, Gio, GLib, GObject, Gtk, Pango
from . import dialogs, theme
from .background import work
from .core import archive, ops, servers, video
from .core.paths import FORMATS, split_name
from .folderview import accept_files
from .inspector import Inspector
from .items import copy_text, is_local, readable_path
from .palette import Palette
from .pane import Pane, tool
from .preview import QuickLook
from .settings import settings
from .sidebar import Sidebar, add_bookmark
from .terminal import Terminal

E = Gio.IOErrorEnum
COPIED = "x-special/gnome-copied-files"
# (section, name, action, keys, whether the window handles the keys itself)
COMMANDS = [
    ("Files", "Open", "open", "Enter", None), ("Files", "Open in New Tab", "open-tab", "Ctrl+Enter", None), ("Files", "Quick Look", "quick-look", "Space", None), ("Files", "New Folder…", "new-folder", "Ctrl+Shift+N", "<Control><Shift>n"),
    ("Files", "New Text File…", "new-file", "", None), ("Files", "Rename…", "rename", "F2", None), ("Files", "Duplicate", "duplicate", "Ctrl+D", None), ("Files", "Move to Trash", "trash", "Delete", None),
    ("Files", "Delete Permanently…", "delete", "Shift+Delete", None), ("Files", "Copy to Other Pane", "copy-across", "Shift+F5", "<Shift>F5"), ("Files", "Move to Other Pane", "move-across", "Shift+F6", "<Shift>F6"),
    ("Files", "Compress to .zip", "zip", "", None), ("Files", "Compress to .tar.gz", "targz", "", None), ("Files", "Extract Here", "extract", "", None), ("Files", "Convert Videos…", "convert-video", "", None), ("Files", "Permissions…", "permissions", "", None), ("Files", "SHA-256 Checksum…", "checksum", "", None),
    ("Files", "Empty Trash…", "empty-trash", "", None),
    ("Edit", "Undo", "undo", "Ctrl+Z", None), ("Edit", "Cut", "cut", "Ctrl+X", None), ("Edit", "Copy", "copy", "Ctrl+C", None), ("Edit", "Paste", "paste", "Ctrl+V", None), ("Edit", "Select All", "select-all", "Ctrl+A", None), ("Edit", "Select None", "select-none", "Ctrl+Shift+A", None),
    ("Edit", "Copy Path", "copy-plain-path", "Ctrl+Alt+C", "<Control><Alt>c"),
    ("Go", "Jump To…", "palette", "Ctrl+K", "<Control>k"), ("Go", "Connect to Server…", "connect", "Ctrl+Shift+K", "<Control><Shift>k"), ("Go", "Type a Path…", "edit-path", "Ctrl+L", "<Control>l"), ("Go", "Find Files…", "find", "Ctrl+F", "<Control>f"),
    ("Go", "Filter This Folder", "filter", "Ctrl+Shift+F", "<Control><Shift>f"), ("Go", "Back", "back", "Alt+Left", "<Alt>Left"), ("Go", "Forward", "forward", "Alt+Right", "<Alt>Right"), ("Go", "Enclosing Folder", "up", "Alt+Up", "<Alt>Up"),
    ("Go", "Home", "home", "Alt+Home", "<Alt>Home"), ("Go", "Add This Folder to Bookmarks", "bookmark", "Ctrl+B", "<Control>b"),
    ("View", "As List", "view-list", "Ctrl+1", "<Control>1"), ("View", "As Icons", "view-icons", "Ctrl+2", "<Control>2"), ("View", "Two Panes", "dual", "F3", "F3"), ("View", "Terminal", "terminal", "F4", "F4"), ("View", "Inspector", "inspector", "F9", "F9"),
    ("View", "Show Hidden Files", "hidden", "Ctrl+H", "<Control>h"), ("View", "Other Pane", "switch-pane", "F6", "F6"), ("View", "Bigger Icons", "zoom-in", "Ctrl++", "<Control>plus|<Control>equal|<Control>KP_Add"), ("View", "Smaller Icons", "zoom-out", "Ctrl+−", "<Control>minus|<Control>KP_Subtract"),
    ("View", "Refresh", "refresh", "F5", "F5|<Control>r"), ("View", "Toolbar Button Colors…", "toolbar-colors", "", None),
    ("Window", "New Tab", "new-tab", "Ctrl+T", "<Control>t"), ("Window", "Close Tab", "close-tab", "Ctrl+W", "<Control>w"), ("Window", "Reopen Closed Tab", "reopen-tab", "Ctrl+Shift+T", "<Control><Shift>t"), ("Window", "Next Tab", "next-tab", "Ctrl+Page Down", "<Control>Page_Down|<Control>Tab"),
    ("Window", "Previous Tab", "previous-tab", "Ctrl+Page Up", "<Control>Page_Up|<Control><Shift>Tab"), ("Window", "New Window", "new-window", "Ctrl+N", "<Control>n"), ("Window", "Preferences…", "preferences", "Ctrl+,", "<Control>comma"), ("Window", "Keyboard Shortcuts", "shortcuts", "Ctrl+?", "<Control>question"),
]
KEYS = {action: keys for _, _, action, keys, _ in COMMANDS}


def menu(*sections):
    """Each section is a list of (name, action) or (name, Gio.Menu)."""
    whole = Gio.Menu()
    for section in sections:
        part = Gio.Menu()
        for name, target in section:
            if isinstance(target, str):
                item = Gio.MenuItem.new(name, "win." + target)
                if accel := next((k.split("|")[0] for _, _, a, _, k in COMMANDS if a == target and k), LOCAL.get(target)):
                    item.set_attribute_value("accel", GLib.Variant("s", accel))
                part.append_item(item)
            else:
                part.append_submenu(name, target)
        if part.get_n_items():
            whole.append_section(None, part)
    return whole


LOCAL = {"open": "Return", "open-tab": "<Control>Return", "quick-look": "space", "rename": "F2", "duplicate": "<Control>d", "trash": "Delete", "delete": "<Shift>Delete", "undo": "<Control>z", "cut": "<Control>x", "copy": "<Control>c", "paste": "<Control>v", "select-all": "<Control>a"}


class Window(Adw.ApplicationWindow):
    def __init__(self, app, folders=None, select=None):
        super().__init__(application=app, title="FinderBreck", default_width=settings["width"], default_height=settings["height"], icon_name=app.get_application_id())
        self.add_css_class("fb")
        self.app, self.closed, self.undos, self.jobs, self.quick, self.active, self.popover, self.last_toast = app, [], [], [], None, None, None, None
        self.set_size_request(620, 380)
        if settings["maximized"]:
            self.maximize()
        self._actions()
        self.panes = [Pane(self), Pane(self)]
        self.active = self.panes[0]
        saved = settings["tabs"] if settings["restore"] and not folders else []
        for number, pane in enumerate(self.panes):
            uris = saved[number] if len(saved) > number and isinstance(saved[number], list) else []
            # Servers aren't reopened: that could ask for a password at launch.
            places = [Gio.File.new_for_uri(u) for u in uris if isinstance(u, str) and u.startswith(("file:", "trash:"))] or [Gio.File.new_for_path((GLib.get_user_special_dir(GLib.UserDirectory.DIRECTORY_DOWNLOAD) if number else None) or GLib.get_home_dir())]
            if folders and not number:
                places = folders
            for place in places:
                pane.add(place)
        if select:
            self.panes[0].view.wanted = select
        self._build()
        self.set_dual(settings["dual"])
        self.activate_pane(self.panes[0])
        self.watcher = self._setting_changed
        settings.watchers.append(self.watcher)
        self.connect("close-request", self._closing)
        GLib.idle_add(lambda: self.view.take_focus() and False)

    # Layout

    def _build(self):
        header = Adw.HeaderBar(title_widget=Adw.WindowTitle(title="FinderBreck"))
        self.heading = header.get_title_widget()
        jump = tool("edit-find-symbolic", "Jump To (Ctrl+K)", "win.palette", button_id="jump")
        server = tool("network-server-symbolic", "Connect to Server (Ctrl+Shift+K)", "win.connect", button_id="server")
        folder = tool("folder-new-symbolic", "New Folder (Ctrl+Shift+N)", "win.new-folder", button_id="new-folder")
        conv_video = tool("video-x-generic-symbolic", "Convert Video (MP4, MOV, M4V, WebM, GIF, M4A)", "win.convert-video", button_id="convert-video")
        for button in (jump, server, folder, conv_video):
            header.pack_start(button)
        main = Gtk.MenuButton(icon_name="open-menu-symbolic", tooltip_text="Menu", primary=True, css_classes=["tool-menu", "tb-menu"], menu_model=menu(
            [("New Window", "new-window"), ("New Tab", "new-tab"), ("Reopen Closed Tab", "reopen-tab")], [("Undo", "undo"), ("Paste", "paste"), ("Select All", "select-all")],
            [("Jump To…", "palette"), ("Find Files…", "find"), ("Connect to Server…", "connect"), ("Add Folder to Bookmarks", "bookmark")],
            [("Two Panes", "dual"), ("Inspector", "inspector"), ("Terminal", "terminal"), ("Hidden Files", "hidden")],
            [("Empty Trash…", "empty-trash")], [("Toolbar Button Colors…", "toolbar-colors"), ("Preferences…", "preferences"), ("Keyboard Shortcuts", "shortcuts"), ("About FinderBreck", "about")]))
        header.pack_end(main)
        for icon, tip, action, bid in (("sidebar-show-right-symbolic", "Inspector (F9)", "win.inspector", "inspector"), ("utilities-terminal-symbolic", "Terminal (F4)", "win.terminal", "terminal"), ("view-dual-symbolic", "Two Panes (F3)", "win.dual", "dual")):
            header.pack_end(tool(icon, tip, action, toggle=True, button_id=bid))
        self.sidebar, self.inspector, self.terminal = Sidebar(self), Inspector(self), Terminal(self)
        self.split = Gtk.Paned(start_child=self.panes[0], end_child=self.panes[1], shrink_start_child=False, shrink_end_child=False, wide_handle=False, vexpand=True)
        self.deck = Gtk.Paned(orientation=Gtk.Orientation.VERTICAL, start_child=self.split, end_child=self.terminal, shrink_start_child=False, shrink_end_child=False, resize_end_child=False)
        self.right = Gtk.Paned(start_child=self.deck, end_child=self.inspector, shrink_start_child=False, shrink_end_child=False, resize_end_child=False)
        self.left = Gtk.Paned(start_child=self.sidebar, end_child=self.right, shrink_start_child=False, shrink_end_child=False, resize_start_child=False, position=settings["sidebar_width"], vexpand=True)
        self.sidebar.set_size_request(170, -1)
        self.inspector.set_size_request(settings["inspector_width"], -1)
        self.terminal.set_size_request(-1, 210)
        self.inspector.set_visible(settings["inspector"])
        self.terminal.set_visible(False)
        self.job_name, self.job_bar = Gtk.Label(xalign=0, ellipsize=Pango.EllipsizeMode.MIDDLE), Gtk.ProgressBar(valign=Gtk.Align.CENTER)
        words = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=5, hexpand=True)
        words.append(self.job_name)
        words.append(self.job_bar)
        stop = Gtk.Button(label="Stop", css_classes=["tool"], valign=Gtk.Align.CENTER)
        stop.connect("clicked", lambda *_: [job.cancel() for job in self.jobs])
        row = Gtk.Box(spacing=14, css_classes=["jobs"])
        row.append(words)
        row.append(stop)
        self.job_row = Gtk.Revealer(child=row, transition_type=Gtk.RevealerTransitionType.SLIDE_UP)
        self.toasts = Adw.ToastOverlay(child=self.left)
        bar = Adw.ToolbarView(content=self.toasts)
        bar.add_top_bar(header)
        bar.add_bottom_bar(self.job_row)
        self.set_content(bar)

    @property
    def view(self):
        return self.active.view if self.active else None

    @property
    def other(self):
        return self.panes[1] if self.active is self.panes[0] else self.panes[0]

    def pane_of(self, view):
        return next((p for p in getattr(self, "panes", []) if view in p.views()), None)

    def activate_pane(self, pane):
        changed, self.active = self.active is not pane, pane
        for one in self.panes:
            (one.add_css_class if one is pane else one.remove_css_class)("active")
        if changed or not self.heading.get_title():
            self.selection_changed()

    def set_dual(self, on):
        self.panes[1].set_visible(on)
        (self.split.add_css_class if on else self.split.remove_css_class)("dual")
        if on:
            GLib.idle_add(lambda: self.split.set_position(self.split.get_width() // 2) and False)
        elif self.active is self.panes[1]:
            self.activate_pane(self.panes[0])
            self.view.take_focus()

    def selection_changed(self):
        if not hasattr(self, "inspector"):
            return
        view, chosen = self.view, self.view.selection()
        from .items import place_name
        self.heading.set_title(place_name(view.folder))
        self.sidebar.mark()
        if self.inspector.get_visible():
            self.inspector.show(chosen)
        if self.quick and len(chosen) == 1:
            self.quick.show_item(chosen[0])
        trash, some, one = view.folder.get_uri() == "trash:///", bool(chosen), len(chosen) == 1
        has_videos = any(not i.is_dir and is_local(i.file) and video.is_video(i.name) for i in chosen)
        enabled = {"open": some, "open-tab": some, "quick-look": some, "rename": some and not trash, "duplicate": some and not trash, "trash": some and not trash, "delete": some, "cut": some and not trash, "copy": some, "copy-path": some or not trash,
                   "zip": some and not trash, "targz": some and not trash, "convert-video": has_videos and not trash and bool(readable_path(view.folder)), "permissions": some and not trash and all(is_local(i.file) for i in chosen), "checksum": one and not chosen[0].is_dir and bool(chosen[0].file.get_path()), "restore": some and trash,
                   "extract": one and not trash and archive.can_extract(chosen[0].name), "copy-across": some and settings["dual"], "move-across": some and settings["dual"] and not trash, "paste": not trash, "new-folder": not trash, "new-file": not trash, "undo": bool(self.undos),
                   "back": bool(view.history), "forward": bool(view.future), "open-with": one and not chosen[0].is_dir, "reopen-tab": bool(self.closed)}
        for name, on in enumerate_dict(enabled):
            self.lookup_action(name).set_enabled(on)

    def _setting_changed(self, key):
        if key in ("accent", "scheme"):
            theme.apply()
            self.inspector.shown = None
            for view in self.views():
                view.redraw()
        elif key in ("toolbar_colors", "toolbar_color_style"):
            theme.apply()
        elif key == "hidden":
            self.lookup_action("hidden").set_state(GLib.Variant("b", settings["hidden"]))
            for view in self.views():
                view.arrange()
        elif key == "icon_size":
            for view in self.views():
                view.redraw()

    def views(self):
        return [view for pane in self.panes for view in pane.views()]

    def _closing(self, *_):
        if self.jobs:
            dialogs.ask(self, "Stop what’s in progress?", "Files are still being copied or moved. Anything unfinished will be cleaned up.", [("cancel", "Keep Going"), ("stop", "Stop and Close")], lambda key: key == "stop" and self._stop_and_close(), destructive="stop")
            return True
        settings["tabs"] = [[view.folder.get_uri() for view in pane.views()] for pane in self.panes]
        settings["maximized"] = self.is_maximized()
        if not self.is_maximized():
            settings["width"], settings["height"] = self.get_width(), self.get_height()
        settings["sidebar_width"] = self.left.get_position()
        settings.save()
        settings.watchers.remove(self.watcher)
        for view in self.views():
            view.close()
        return False

    def _stop_and_close(self):
        for job in self.jobs:
            job.cancel()
        GLib.timeout_add(100, lambda: bool(self.jobs) or (self.close() and False))

    # Actions

    def _actions(self):
        v = lambda name: lambda: getattr(self.view, name)()
        plain = {"open": lambda: self.open_items(self.view.selection()), "open-tab": lambda: [self.open_tab(i.place, False) for i in self.view.selection() if i.is_dir], "quick-look": self.quick_look, "new-folder": self.new_folder, "new-file": self.new_file,
                 "rename": self.rename, "duplicate": lambda: self.transfer([i.file for i in self.view.selection()], self.view.folder, False), "trash": lambda: self.trash([i.file for i in self.view.selection()]), "delete": lambda: self.delete([i.file for i in self.view.selection()]),
                 "copy-across": lambda: self.transfer([i.file for i in self.view.selection()], self.other.view.folder, False), "move-across": lambda: self.transfer([i.file for i in self.view.selection()], self.other.view.folder, True),
                 "zip": lambda: self.compress(".zip"), "targz": lambda: self.compress(".tar.gz"), "extract": self.extract, "convert-video": self.convert_video, "permissions": self.permissions, "checksum": lambda: dialogs.checksum(self, self.view.selection()[0]), "empty-trash": self.empty_trash, "restore": self.restore,
                 "undo": self.undo, "cut": lambda: self.copy(True), "copy": self.copy, "paste": self.paste, "select-all": lambda: self.view.model.select_all(), "select-none": lambda: self.view.model.unselect_all(), "copy-plain-path": lambda: self.copy_path("posix"),
                 "palette": lambda: Palette(self, [(n, "win." + a, k) for _, n, a, k, _ in COMMANDS if a != "palette" and self.lookup_action(a).get_enabled()]).present(self), "connect": lambda: dialogs.Connect(self).present(self), "edit-path": lambda: self.active.edit_path(),
                 "find": lambda: dialogs.Find(self, self.view.folder).present(self), "filter": lambda: self.active.filter.grab_focus(), "back": v("back"), "forward": v("forward"), "up": v("up"), "home": lambda: self.view.go(Gio.File.new_for_path(GLib.get_home_dir())),
                 "bookmark": lambda: (add_bookmark(self.view.folder.get_uri()), self.toast("Added to Bookmarks")), "view-list": lambda: self.view.set_mode("list"), "view-icons": lambda: self.view.set_mode("icons"), "switch-pane": self.switch_pane,
                 "zoom-in": lambda: self.zoom(1), "zoom-out": lambda: self.zoom(-1), "refresh": lambda: (self.view.load(), self.sidebar.refresh()), "new-tab": lambda: self.open_tab(self.view.folder), "close-tab": self.close_tab, "reopen-tab": self.reopen_tab,
                 "next-tab": lambda: self.active.tabs.select_next_page() or self.view.take_focus(), "previous-tab": lambda: self.active.tabs.select_previous_page() or self.view.take_focus(), "new-window": lambda: self.app.open_window([self.view.folder]),
                 "preferences": lambda: dialogs.preferences(self.app, self), "toolbar-colors": lambda: dialogs.ToolbarColors(self).present(self), "shortcuts": self.show_shortcuts, "about": self.about, "menu": self.menu_by_key, "properties": self.show_properties, "open-other": self.open_other}
        for name, function in plain.items():
            action = Gio.SimpleAction.new(name, None)
            action.connect("activate", lambda _a, _p, f=function: self._busy() or f())
            self.add_action(action)
        for name, function in {"copy-path": self.copy_path, "open-with": self.open_with, "sort": lambda key: self.view.sort_by(key)}.items():
            action = Gio.SimpleAction.new(name, GLib.VariantType.new("s"))
            action.connect("activate", lambda _a, p, f=function: self._busy() or f(p.unpack()))
            self.add_action(action)
        for name, function in {"dual": self.set_dual, "inspector": self._show_inspector, "terminal": self._show_terminal, "hidden": None}.items():
            action = Gio.SimpleAction.new_stateful(name, None, GLib.Variant("b", settings[name] and name != "terminal"))
            action.connect("change-state", self._toggled, function)
            self.add_action(action)

    def _busy(self):
        """Whether a question or panel is open. Shortcuts must not change files behind it."""
        front = self.get_visible_dialog()
        return bool(front) and not isinstance(front, Palette)

    def _toggled(self, action, state, function):
        action.set_state(state)
        if action.get_name() != "terminal":
            settings[action.get_name()] = state.unpack()
        if function:
            function(state.unpack())
        self.selection_changed()

    def _show_inspector(self, on):
        self.inspector.set_visible(on)

    def _show_terminal(self, on):
        self.terminal.set_visible(on)
        self.terminal.start() if on else self.view.take_focus()

    def show_properties(self):
        self.lookup_action("inspector").change_state(GLib.Variant("b", not settings["inspector"]))

    def zoom(self, by):
        sizes = [40, 56, 72, 96, 128, 168]
        settings["icon_size"] = sizes[max(0, min(len(sizes) - 1, sizes.index(min(sizes, key=lambda s: abs(s - settings["icon_size"]))) + by))]

    def switch_pane(self):
        if not settings["dual"]:
            self.lookup_action("dual").change_state(GLib.Variant("b", True))
        self.activate_pane(self.other)
        self.view.take_focus()

    # Tabs and places

    def open_tab(self, folder, select=True):
        self.active.add(folder, select)
        if select:
            self.view.take_focus()

    def open_in_other_pane(self, folder):
        self.lookup_action("dual").change_state(GLib.Variant("b", True))
        self.other.view.go(folder)

    def close_tab(self):
        tabs = self.active.tabs
        tabs.close_page(tabs.get_selected_page())

    def last_tab_closed(self, pane):
        """The only tab in a pane: closes the second pane, or the window."""
        self.closed.pop()
        if settings["dual"]:
            if pane is self.panes[0]:  # Keep what was in the other pane.
                pane.view.go(self.panes[1].view.folder)
            self.lookup_action("dual").change_state(GLib.Variant("b", False))
        else:
            self.close()

    def reopen_tab(self):
        if self.closed:
            self.open_tab(Gio.File.new_for_uri(self.closed.pop()))

    def go_to_text(self, text):
        """A typed path or server. Returns whether it made sense."""
        if servers.is_address(text):
            try:
                uri = servers.parse(text)
            except ValueError as error:
                self.toast(str(error))
                return False
            settings.remember("servers", uri, 12)
            self.view.go(Gio.File.new_for_uri(uri))
            return True
        if "://" in text or text.startswith(("trash:", "network:")):
            file = Gio.File.new_for_uri(text)
        else:
            path = os.path.expanduser(text)
            file = Gio.File.new_for_path(path if path.startswith("/") else os.path.join(self.view.folder.get_path() or GLib.get_home_dir(), path))
            if not file.query_exists(None):
                self.toast(f"There’s nothing at {file.get_path()}")
                return False
        self.view.go(file)
        return True

    def mount(self, file, done, cancellable=None):
        """Connects to a server. The desktop asks for the password and can keep it. done(error or None)."""
        def finished(_file, result):
            try:
                file.mount_enclosing_volume_finish(result)
                done(None)
            except GLib.Error as error:
                done(None if ops.failed_with(error, E.ALREADY_MOUNTED) else error)
        file.mount_enclosing_volume(Gio.MountMountFlags.NONE, Gtk.MountOperation(parent=self), cancellable, finished)

    def mount_volume(self, volume):
        def finished(_volume, result):
            try:
                volume.mount_finish(result)
                self.view.go(volume.get_mount().get_default_location())
            except GLib.Error as error:
                if not ops.failed_with(error, E.FAILED_HANDLED):
                    self.toast(ops.explain(error))
        volume.mount(Gio.MountMountFlags.NONE, Gtk.MountOperation(parent=self), None, finished)

    def eject(self, mount):
        root, name = mount.get_root(), mount.get_name()
        home = Gio.File.new_for_path(GLib.get_home_dir())
        for view in self.views():  # An open folder keeps the disk busy.
            if view.folder.equal(root) or view.folder.has_prefix(root):
                view.go(home)

        def finished(_mount, result):
            try:
                (mount.eject_with_operation_finish if mount.can_eject() else mount.unmount_with_operation_finish)(result)
                self.toast(f"“{name}” is safe to remove" if root.is_native() else f"Disconnected from “{name}”")
            except GLib.Error as error:
                if not ops.failed_with(error, E.FAILED_HANDLED):
                    self.toast(ops.explain(error))
        (mount.eject_with_operation if mount.can_eject() else mount.unmount_with_operation)(Gio.MountUnmountFlags.NONE, Gtk.MountOperation(parent=self), None, finished)

    # Opening

    def open_items(self, items):
        folders, files = [i for i in items if i.is_dir], [i for i in items if not i.is_dir]
        if self.view.folder.get_uri() == "trash:///" and files:
            self.toast("Put it back first, then open it")
            return
        if len(folders) == 1 and not files:
            self.view.go(folders[0].place)
        else:
            for item in folders:
                self.open_tab(item.place, False)
        for item in files:
            self._launch(item, None)

    def _launch(self, item, app):
        context = self.get_display().get_app_launch_context()

        def finished(_source, result):
            try:
                Gio.AppInfo.launch_default_for_uri_finish(result)
            except GLib.Error:
                self.open_other(item)
        if app:
            try:
                app.launch_uris([item.uri], context)
            except GLib.Error as error:
                self.toast(ops.explain(error))
        else:
            Gio.AppInfo.launch_default_for_uri_async(item.uri, context, None, finished)

    def open_with(self, app_id):
        app = next((a for a in Gio.AppInfo.get_all() if a.get_id() == app_id), None)
        if app:
            for item in self.view.selection():
                self._launch(item, app)

    def open_other(self, item=None):
        item = item or self.view.selection()[0]
        launcher = Gtk.FileLauncher(file=item.file, always_ask=True)

        def finished(_launcher, result):
            try:
                launcher.launch_finish(result)
            except GLib.Error as error:
                if not error.matches(Gtk.dialog_error_quark(), Gtk.DialogError.DISMISSED):
                    self.toast(f"No app here opens “{item.display}”")
        launcher.launch(self, None, finished)

    def quick_look(self):
        if self.quick:
            self.quick.close()
            return
        chosen = self.view.selection()
        if chosen:
            self.quick = QuickLook(self)
            self.quick.connect("close-request", lambda *_: setattr(self, "quick", None))
            self.quick.show_item(chosen[0])
            self.quick.present()

    # Jobs

    def run_job(self, kind, title, sources, dest=None, done=None, quiet=False):
        def ask(source, existing, folders):
            answer, ready = [], threading.Event()
            GLib.idle_add(lambda: dialogs.conflict(self, job, source, existing, folders, lambda *a: (answer.extend(a), ready.set())) and False)
            ready.wait()
            return tuple(answer)
        job = ops.Job(kind, title, sources, dest, ask, lambda j: GLib.idle_add(lambda: self._finished(j, done, quiet) and False))
        self.jobs.append(job)
        GLib.timeout_add(350, self._progress)
        self.app.hold()
        job.start()
        return job

    def _progress(self):
        if not self.jobs:
            return False
        job = self.jobs[0]
        self.job_row.set_reveal_child(True)
        more = f"  (and {len(self.jobs) - 1} more)" if len(self.jobs) > 1 else ""
        self.job_name.set_text(f"{job.title}: {job.current}{more}")
        self.job_bar.set_fraction(job.fraction) if job.fraction else self.job_bar.pulse()
        return len(self.jobs) > 0 and self._again()

    def _again(self):
        GLib.timeout_add(120, self._progress)
        return False

    def _finished(self, job, done, quiet):
        self.app.release()
        self.jobs.remove(job)
        if not self.jobs:
            self.job_row.set_reveal_child(False)
        if job.undo and job.kind != "undo":
            self.undos.append(job)
            del self.undos[:-30]
        touched = {f.get_parent().get_uri() for f in [*job.sources, *job.made] if f.get_parent()} | {"trash:///"}
        for view in (v for w in self.app.get_windows() if isinstance(w, Window) for v in w.views()):
            if view.folder.get_uri() in touched:
                here = [f.get_basename() for f in job.made if f.get_parent() and f.get_parent().equal(view.folder)]
                if here and view is self.view and job.kind != "undo":
                    view.wanted = here
                view.load()
        if job.no_trash:
            self.delete(job.no_trash, no_trash=True)
        if job.errors:
            self._report(job)
        elif job.stopped:
            self.toast("Stopped")
        elif not quiet and (job.made or job.kind in ("trash", "delete")) and not job.no_trash:
            self.toast(self._words(job), bool(job.undo) and job.kind != "undo")
        elif job.kept and not job.made:
            self.toast(f"Kept {job.kept} item{'' if job.kept == 1 else 's'} that {'was' if job.kept == 1 else 'were'} already there")
        if done:
            done(job)
        self.selection_changed()

    def _words(self, job):
        count = len(job.sources) or len(job.made)
        what = f"“{(job.made or job.sources)[0].get_basename()}”" if count == 1 and job.kind != "restore" else f"{count} item{'' if count == 1 else 's'}"
        kept = f", {job.kept} left as {'it was' if job.kept == 1 else 'they were'}" if job.kept else ""
        words = {"copy": "Copied {}", "move": "Moved {}", "trash": "Moved {} to the Trash", "delete": "Deleted {}", "restore": "Put back {}", "rename": "Renamed {}", "undo": "Undone"}
        return words[job.kind].replace("{}", what) + kept

    def _report(self, job):
        lines = [(f"{file.get_basename()}: " if file else "") + reason for file, reason in job.errors]
        text = Gtk.Label(label="\n".join(lines[:40]) + (f"\nand {len(lines) - 40} more" if len(lines) > 40 else ""), wrap=True, xalign=0, selectable=True, can_focus=False)
        box = Gtk.ScrolledWindow(child=text, propagate_natural_height=True, max_content_height=240, hscrollbar_policy=Gtk.PolicyType.NEVER)
        good = f"{len(job.made)} finished. " if job.made else ""
        dialogs.ask(self, "Some of that didn’t work" if job.made or len(job.sources) > len(job.errors) else "That didn’t work", good.strip(), [("cancel", "OK")], lambda _k: None, extra=box)

    def toast(self, text, undo=False):
        toast = Adw.Toast(title=GLib.markup_escape_text(text), timeout=5 if undo else 3)
        if undo:
            toast.set_button_label("Undo")
            toast.set_action_name("win.undo")
        if self.last_toast:
            self.last_toast.dismiss()
        self.last_toast = toast
        toast.connect("dismissed", lambda t: self.last_toast is t and setattr(self, "last_toast", None))
        self.toasts.add_toast(toast)

    def transfer(self, files, folder, moving):
        if files:
            self.run_job("move" if moving else "copy", "Moving" if moving else "Copying", files, folder)

    def undo(self):
        if self.undos:
            job = self.undos.pop()
            self.run_job("undo", "Undoing", [], job.undo)

    def trash(self, files):
        if files:
            self.run_job("trash", "Moving to the Trash", files)

    def delete(self, files, no_trash=False):
        if not files:
            return
        what = f"“{ops.label(files[0])}”" if len(files) == 1 else f"these {len(files)} items"
        dialogs.ask(self, f"Delete {what} permanently?", ("This server has no Trash, so this" if no_trash else "This") + " can’t be undone.", [("cancel", "Cancel"), ("delete", "Delete")], lambda key: key == "delete" and self.run_job("delete", "Deleting", files), destructive="delete")

    def empty_trash(self):
        def ready(files, error):
            if error or not files:
                self.toast("The Trash is already empty" if not error else ops.explain(error))
                return
            dialogs.ask(self, "Empty the Trash?", f"{len(files)} item{'' if len(files) == 1 else 's'} will be deleted permanently. This can’t be undone.", [("cancel", "Cancel"), ("delete", "Empty Trash")], lambda key: key == "delete" and self.run_job("delete", "Emptying the Trash", files), destructive="delete")
        work(lambda: [file for file, _ in ops.children(Gio.File.new_for_uri("trash:///"))], ready)

    def restore(self):
        self.run_job("restore", "Putting back", [i.file for i in self.view.selection()])

    def new_folder(self):
        folder = self.view.folder

        def make(name):
            try:
                made = folder.get_child(name)
                made.make_directory(None)
                self.view.wanted = [name]
                self.view.load()
            except GLib.Error as error:
                self.toast(ops.explain(error))
        dialogs.ask_name(self, "New Folder", ops.free_name(folder, "New Folder", ""), "Create", make, False, self._taken)

    def new_file(self):
        folder = self.view.folder

        def make(name):
            try:
                folder.get_child(name).create(Gio.FileCreateFlags.NONE, None).close(None)
                self.view.wanted = [name]
                self.view.load()
            except GLib.Error as error:
                self.toast(ops.explain(error))
        dialogs.ask_name(self, "New Text File", ops.free_name(folder, "Untitled.txt", ""), "Create", make, True, self._taken)

    def _taken(self, name):
        return "Already taken" if any(i.name == name for i in self.view.items) else None

    def rename(self):
        chosen = self.view.selection()
        if len(chosen) == 1:
            item = chosen[0]
            dialogs.ask_name(self, "Rename", item.name, "Rename", lambda name: name != item.name and self.run_job("rename", "Renaming", [item.file], [name], quiet=True), not item.is_dir, self._taken)
        elif chosen:
            dialogs.BatchRename(self, chosen, {i.name for i in self.view.items}, lambda names: self.run_job("rename", "Renaming", [i.file for i in chosen], names)).present(self)

    def _archive(self, title, function):
        """Runs compress or extract with the progress bar and Stop button."""
        job, folder = ops.Job("copy", title, []), self.view.folder
        self.jobs.append(job)
        GLib.timeout_add(350, self._progress)

        def done(path, error):
            self.jobs.remove(job)
            self.job_row.set_reveal_child(bool(self.jobs))
            if isinstance(error, ops.Stopped):
                self.toast("Stopped")
            elif error:
                dialogs.ask(self, "That didn’t work", ops.explain(error), [("cancel", "OK")], lambda _k: None)
            else:
                made = Gio.File.new_for_path(path)
                job.undo, job.made = [("made", made)], [made]
                self.undos.append(job)
                self.toast(f"Made “{made.get_basename()}”", True)
                if folder.equal(self.view.folder):
                    self.view.wanted = [made.get_basename()]
                    self.view.load()
            self.selection_changed()
        work(lambda: function(job.check, lambda name: setattr(job, "current", name)), done)

    def compress(self, ext):
        chosen, folder = self.view.selection(), readable_path(self.view.folder)
        name = split_name(chosen[0].name)[0] if len(chosen) == 1 and not chosen[0].is_dir else chosen[0].name if len(chosen) == 1 else "Archive"
        self._archive("Compressing", lambda check, progress: archive.compress([i.file.get_path() for i in chosen], folder, name + ext, check, progress))

    def extract(self):
        item, folder = self.view.selection()[0], readable_path(self.view.folder)
        self._archive("Extracting", lambda check, progress: archive.extract(item.file.get_path(), folder, check, progress))

    def convert_video(self, items=None):
        chosen = items if items is not None else self.view.selection()
        videos = [i.file.get_path() for i in chosen if not i.is_dir and is_local(i.file) and video.is_video(i.name) and i.file.get_path()]
        folder_path = readable_path(self.view.folder)
        if not videos or not folder_path:
            self.toast("Select a local video file first")
            return
        dialogs.ConvertVideo(self, videos, folder_path, self._run_video_conversion).present(self)

    def _run_video_conversion(self, pairs, options):
        folder = self.view.folder
        job = ops.Job("copy", "Converting video", [Gio.File.new_for_path(src) for src, _ in pairs])
        self.jobs.append(job)
        GLib.timeout_add(350, self._progress)

        def run():
            made = []
            for index, (src, dst) in enumerate(pairs):
                job.check()
                job.current = os.path.basename(dst)
                job.fraction = index / max(1, len(pairs))
                out = video.convert(
                    src, dst,
                    fmt=options["fmt"],
                    resolution=options["resolution"],
                    codec=options["codec"],
                    strip_audio=options["strip_audio"],
                    optimize_web=options["optimize_web"],
                    check=job.check,
                )
                made.append(out)
                job.fraction = (index + 1) / max(1, len(pairs))
            return made

        def done(made, error):
            self.jobs.remove(job)
            self.job_row.set_reveal_child(bool(self.jobs))
            if isinstance(error, ops.Stopped):
                self.toast("Stopped")
            elif error:
                dialogs.ask(self, "That didn’t work", ops.explain(error), [("cancel", "OK")], lambda _k: None)
            elif made:
                files = [Gio.File.new_for_path(p) for p in made]
                job.undo, job.made = [("made", f) for f in files], files
                self.undos.append(job)
                label = f"Converted “{files[0].get_basename()}”" if len(files) == 1 else f"Converted {len(files)} videos"
                self.toast(label, True)
                if folder.equal(self.view.folder):
                    self.view.wanted = [f.get_basename() for f in files]
                    self.view.load()
            self.selection_changed()

        work(run, done)

    def permissions(self):
        dialogs.permissions(self, self.view.selection(), lambda problems: (self.view.load(), self.toast(problems[0] if problems else "Permissions changed")))

    # Clipboard

    def copy(self, cut=False):
        files = [i.file for i in self.view.selection()]
        if not files:
            return
        listed = ("cut" if cut else "copy") + "\n" + "\n".join(f.get_uri() for f in files)
        self.get_clipboard().set_content(Gdk.ContentProvider.new_union([
            Gdk.ContentProvider.new_for_bytes(COPIED, GLib.Bytes.new(listed.encode())), Gdk.ContentProvider.new_for_value(GObject.Value(Gdk.FileList, Gdk.FileList.new_from_list(files))),
            Gdk.ContentProvider.new_for_value("\n".join(copy_text(f, "posix") for f in files))]))
        self.app.set_cut({f.get_uri() for f in files} if cut else set())
        self.toast(f"{'Cut' if cut else 'Copied'} {len(files)} item{'' if len(files) == 1 else 's'}. Paste where you want {'it' if len(files) == 1 else 'them'}.")

    def paste(self):
        clipboard, folder = self.get_clipboard(), self.view.folder
        formats = clipboard.get_formats()

        def text(stream, result):
            try:
                data = stream.read_bytes_finish(result).get_data().decode()
            except (GLib.Error, UnicodeDecodeError):
                return
            what, *uris = [line.strip() for line in data.splitlines() if line.strip()]
            self.transfer([Gio.File.new_for_uri(u) for u in uris], folder, what == "cut")
            if what == "cut":
                self.app.set_cut(set())
                clipboard.set_content(None)

        def opened(_clipboard, result):
            try:
                stream, _kind = clipboard.read_finish(result)
                stream.read_bytes_async(4 << 20, GLib.PRIORITY_DEFAULT, None, text)
            except GLib.Error as error:
                self.toast(ops.explain(error))

        def listed(_clipboard, result):
            try:
                self.transfer(clipboard.read_value_finish(result).get_files(), folder, False)
            except GLib.Error as error:
                self.toast(ops.explain(error))
        if formats.contain_mime_type(COPIED):
            clipboard.read_async([COPIED], GLib.PRIORITY_DEFAULT, None, opened)
        elif formats.contain_gtype(Gdk.FileList):
            clipboard.read_value_async(Gdk.FileList, GLib.PRIORITY_DEFAULT, None, listed)
        else:
            self.toast("There are no files to paste")

    def copy_path(self, style):
        files = [i.file for i in self.view.selection()] or [self.view.folder]
        text = "\n".join(copy_text(f, style) for f in files)
        self.get_clipboard().set(text)
        self.toast("Copied " + (text if len(text) < 70 and "\n" not in text else f"{len(files)} path{'' if len(files) == 1 else 's'}"))

    # Menus and help

    def file_menu(self):
        chosen, view = self.view.selection(), self.view
        ways = Gio.Menu()
        for key, name in FORMATS:
            item = Gio.MenuItem.new(name, None)
            item.set_action_and_target_value("win.copy-path", GLib.Variant("s", key))
            ways.append_item(item)
        if view.folder.get_uri() == "trash:///":
            return menu([("Put Back", "restore"), ("Delete Permanently…", "delete")] if chosen else [], [("Empty Trash…", "empty-trash")])
        if not chosen:
            order = Gio.Menu()
            for key, name in (("name", "Name"), ("size", "Size"), ("modified", "Modified"), ("kind", "Kind")):
                item = Gio.MenuItem.new(name, None)
                item.set_action_and_target_value("win.sort", GLib.Variant("s", key))
                order.append_item(item)
            return menu([("New Folder…", "new-folder"), ("New Text File…", "new-file")], [("Paste", "paste"), ("Select All", "select-all")], [("Sort By", order), ("Copy This Folder’s Path As", ways)], [("Add Folder to Bookmarks", "bookmark"), ("Terminal", "terminal"), ("Refresh", "refresh")])
        opening = [("Open", "open")]
        if any(i.is_dir for i in chosen):
            opening.append(("Open in New Tab", "open-tab"))
        elif len(chosen) == 1:
            apps, listed = Gio.Menu(), Gio.Menu()
            for app in Gio.AppInfo.get_recommended_for_type(chosen[0].type)[:12]:
                item = Gio.MenuItem.new(app.get_display_name(), None)
                item.set_action_and_target_value("win.open-with", GLib.Variant("s", app.get_id()))
                if app.get_icon():
                    item.set_icon(app.get_icon())
                listed.append_item(item)
            apps.append_section(None, listed)
            last = Gio.Menu()
            last.append("Other App…", "win.open-other")
            apps.append_section(None, last)
            opening.append(("Open With", apps))
        opening.append(("Quick Look", "quick-look"))
        across = [("Copy to Other Pane", "copy-across"), ("Move to Other Pane", "move-across")] if settings["dual"] else []
        packed = Gio.Menu()
        packed.append("ZIP (.zip)", "win.zip")
        packed.append("Tar (.tar.gz)", "win.targz")
        extras = [("Permissions…", "permissions")] if is_local(chosen[0].file) else []
        if len(chosen) == 1 and not chosen[0].is_dir:
            extras.append(("SHA-256 Checksum…", "checksum"))
        videos = [i for i in chosen if not i.is_dir and is_local(i.file) and video.is_video(i.name)]
        convert_item = [(("Convert Video…" if len(videos) == 1 else "Convert Videos…"), "convert-video")] if videos and readable_path(view.folder) else []
        return menu(opening, [("Cut", "cut"), ("Copy", "copy"), ("Paste", "paste"), ("Duplicate", "duplicate"), *across], [("Rename…", "rename"), ("Copy Path As", ways)],
                    convert_item + ([("Extract Here", "extract")] if len(chosen) == 1 and archive.can_extract(chosen[0].name) else []) + [("Compress", packed), *extras], [("Move to Trash", "trash"), ("Delete Permanently…", "delete")])

    def show_menu(self, widget, x, y):
        if self.popover:
            self.popover.unparent()
        spot = Gdk.Rectangle()
        point = widget.translate_coordinates(self.toasts, x, y)
        spot.x, spot.y, spot.width, spot.height = int(point[0]), int(point[1]), 1, 1
        self.popover = Gtk.PopoverMenu.new_from_model(self.file_menu())
        self.popover.set_parent(self.toasts)
        self.popover.set_has_arrow(False)
        self.popover.set_halign(Gtk.Align.START)
        self.popover.set_pointing_to(spot)
        self.popover.connect("closed", lambda *_: self.view.take_focus())
        shown = self.popover
        GLib.idle_add(lambda: shown.popup() and False, priority=GLib.PRIORITY_LOW)  # GTK adds the dividers when idle; opening sooner cuts off the last items.

    def menu_by_key(self):
        self.show_menu(self.view, 60, 60)

    def show_shortcuts(self):
        sections = []
        for section, name, _action, keys, _ in COMMANDS:
            if keys:
                if not sections or sections[-1][0] != section:
                    sections.append((section, []))
                sections[-1][1].append((name.rstrip("…"), keys))
        dialogs.shortcuts(self, sections)

    def about(self):
        from . import VERSION
        about = Adw.AboutDialog(application_name="FinderBreck", application_icon=self.app.get_application_id(), version=VERSION, developer_name="Danny Breckenridge", website="https://finderbreck.app", issue_url="https://github.com/dbreck/finderbreck/issues",
                                comments="A file browser with two panes, tabs and server connections. Made for Dad, the first Linux beta tester.")
        about.present(self)


def enumerate_dict(values):
    return list(values.items())
