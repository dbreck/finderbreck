"""One side of the window: tabs, the path, the filter and the files."""
from gi.repository import Adw, Gdk, Gio, GLib, GObject, Gtk, Pango
from . import theme
from .core import servers
from .folderview import FolderView, accept_files
from .items import place_name
from .settings import settings


def tool(icon, tip, action=None, toggle=False, button_id=None, **more):
    classes = ["tool", f"tb-{button_id}"] if button_id else ["tool"]
    button = (Gtk.ToggleButton if toggle else Gtk.Button)(icon_name=icon, tooltip_text=tip, css_classes=classes, valign=Gtk.Align.CENTER, **more)
    if action:
        button.set_action_name(action)
    return button


class Pane(Gtk.Box):
    def __init__(self, window):
        super().__init__(orientation=Gtk.Orientation.VERTICAL, hexpand=True, css_classes=["pane"])
        self.window = window
        self.tabs = Adw.TabView(vexpand=True)
        self.tabs.connect("notify::selected-page", lambda *_: self.show())
        self.tabs.connect("close-page", self._closing)
        self.tabbar = Adw.TabBar(view=self.tabs, autohide=False, expand_tabs=False)
        add = Gtk.Button(icon_name="tab-new-symbolic", tooltip_text="New Tab (Ctrl+T)", css_classes=["flat"])
        add.connect("clicked", lambda *_: (window.activate_pane(self), window.open_tab(self.view.folder)))
        self.tabbar.set_end_action_widget(add)
        self.append(self.tabbar)

        bar = Gtk.Box(spacing=7, css_classes=["bar"])
        self.back = tool("go-previous-symbolic", "Back (Alt+Left)", button_id="back")
        self.forward = tool("go-next-symbolic", "Forward (Alt+Right)", button_id="forward")
        self.above = tool("go-up-symbolic", "Enclosing Folder (Alt+Up)", button_id="up")
        for button, name in ((self.back, "back"), (self.forward, "forward"), (self.above, "up")):
            button.connect("clicked", lambda _b, n=name: (window.activate_pane(self), getattr(self.view, n)()))
        moves = Gtk.Box(css_classes=["linked"])
        moves.append(self.back)
        moves.append(self.forward)
        bar.append(moves)
        bar.append(self.above)
        self.crumbs = Gtk.Box(spacing=3, valign=Gtk.Align.CENTER)
        self.trail = Gtk.ScrolledWindow(child=self.crumbs, vscrollbar_policy=Gtk.PolicyType.NEVER, hscrollbar_policy=Gtk.PolicyType.EXTERNAL, hexpand=True)
        self.trail.get_hadjustment().connect("changed", lambda a: GLib.idle_add(lambda: a.set_value(a.get_upper())))  # Keeps the open folder in sight.
        self.path = Gtk.Entry(hexpand=True, placeholder_text="A folder, or a server like smb://danlinux")
        self.path.connect("activate", self._typed_path)
        leave = Gtk.EventControllerFocus()
        leave.connect("leave", lambda *_: self.where.set_visible_child_name("crumbs"))
        self.path.add_controller(leave)
        escape = Gtk.EventControllerKey()
        escape.connect("key-pressed", lambda _c, key, *_: key == Gdk.KEY_Escape and (self.view.take_focus() or True))
        self.path.add_controller(escape)
        self.where = Gtk.Stack(hexpand=True)
        self.where.add_named(self.trail, "crumbs")
        self.where.add_named(self.path, "path")
        bar.append(self.where)
        edit = tool("document-edit-symbolic", "Type a Path (Ctrl+L)", button_id="edit-path")
        edit.connect("clicked", lambda *_: self.edit_path())
        bar.append(edit)
        self.append(bar)

        second = Gtk.Box(spacing=7, css_classes=["bar"])
        self.filter = Gtk.SearchEntry(placeholder_text="Filter", hexpand=True)
        self.filter.connect("search-changed", self._filtered)
        self.filter.connect("stop-search", lambda *_: (self.filter.set_text(""), self.view.take_focus()))
        self.filter.connect("activate", lambda *_: self.view.take_focus())
        second.append(self.filter)
        self.as_list, self.as_icons = tool("view-list-symbolic", "List (Ctrl+1)", toggle=True, button_id="view-list"), tool("view-grid-symbolic", "Icons (Ctrl+2)", toggle=True, button_id="view-icons")
        self.as_icons.set_group(self.as_list)
        views = Gtk.Box(css_classes=["linked"])
        for button, mode in ((self.as_list, "list"), (self.as_icons, "icons")):
            button.connect("toggled", lambda b, m=mode: b.get_active() and self.view.mode != m and self.view.set_mode(m))
            views.append(button)
        second.append(views)
        self.append(second)
        self.banner = Adw.Banner()
        self.banner.connect("button-clicked", lambda *_: window.activate_action("win.empty-trash", None))
        self.append(self.banner)
        self.append(self.tabs)
        self.status = Gtk.Label(xalign=0, css_classes=["status", "dim", "numeric"], ellipsize=Pango.EllipsizeMode.END)
        self.append(self.status)

    @property
    def view(self):
        page = self.tabs.get_selected_page()
        return page.get_child() if page else None

    def views(self):
        return [self.tabs.get_nth_page(n).get_child() for n in range(self.tabs.get_n_pages())]

    def add(self, folder, select=True):
        view = FolderView(self.window, folder)
        view.connect("changed", lambda v: self._changed(v))
        view.connect("selected", lambda v: v is self.view and self._selected())
        view.connect("focused", lambda v: self.window.activate_pane(self))
        current = self.tabs.get_selected_page()
        page = self.tabs.insert(view, self.tabs.get_page_position(current) + 1) if current else self.tabs.append(view)
        page.set_title(place_name(folder))
        if select:
            self.tabs.set_selected_page(page)
        return view

    def _closing(self, tabs, page):
        view = page.get_child()
        self.window.closed.append(view.folder.get_uri())
        if tabs.get_n_pages() == 1:
            GLib.idle_add(lambda: self.window.last_tab_closed(self) and False)
            tabs.close_page_finish(page, False)
            return True
        view.close()
        tabs.close_page_finish(page, True)
        return True

    def _changed(self, view):
        page = self.tabs.get_page(view)
        page.set_title(place_name(view.folder))
        page.set_tooltip(GLib.markup_escape_text(view.folder.get_parse_name()))
        page.set_loading(view.loading and not view.items)
        if view is self.view:
            self.show()

    def show(self):
        """Brings the controls in line with the open tab."""
        view = self.view
        if not view:
            return
        self.back.set_sensitive(bool(view.history))
        self.forward.set_sensitive(bool(view.future))
        self.above.set_sensitive(view.parent() is not None)
        (self.as_list if view.mode == "list" else self.as_icons).set_active(True)
        if self.filter.get_text() != view.filter:
            self.filter.set_text(view.filter)
        trash = view.folder.get_uri() == "trash:///"
        self.banner.set_title("Items in the Trash can be put back from the right-click menu")
        self.banner.set_button_label("Empty Trash…")
        self.banner.set_revealed(trash and bool(view.items))
        self._show_path(view.folder)
        self._selected()

    def _selected(self):
        self.status.set_text(self.view.summary())
        if self.window.active is self:
            self.window.selection_changed()

    def _show_path(self, folder):
        if getattr(self, "shown", None) == folder.get_uri():
            return
        self.shown = folder.get_uri()
        while child := self.crumbs.get_first_child():
            self.crumbs.remove(child)
        trail, home = [], Gio.File.new_for_path(GLib.get_home_dir())
        step = folder
        while step:
            trail.insert(0, step)
            if step.equal(home):
                break
            step = step.get_parent()
        for index, place in enumerate(trail):
            if index:
                self.crumbs.append(Gtk.Label(label="›", css_classes=["sep"]))
            here = index == len(trail) - 1
            icon = {"Home": "user-home-symbolic", "Computer": "drive-harddisk-symbolic", "Trash": "user-trash-symbolic"}.get(place_name(place)) if not index else None
            button = Gtk.Button(css_classes=["crumb", "here"] if here else ["crumb"], tooltip_text=place.get_parse_name())
            row = Gtk.Box(spacing=6)
            if not index and not place.is_native() and not icon:
                icon = "network-server-symbolic"
            if icon:
                row.append(Gtk.Image(icon_name=icon, pixel_size=14))
            row.append(Gtk.Label(label=place_name(place)))
            button.set_child(row)
            button.connect("clicked", lambda _b, p=place: (self.window.activate_pane(self), self.view.go(p)))
            accept_files(button, lambda p=place: p, self.window)
            self.crumbs.append(button)

    def edit_path(self):
        self.window.activate_pane(self)
        self.path.set_text(self.view.folder.get_parse_name())
        self.where.set_visible_child_name("path")
        self.path.grab_focus()
        self.path.select_region(0, -1)

    def _typed_path(self, entry):
        text = entry.get_text().strip()
        if not text:
            return
        if self.window.go_to_text(text):
            self.view.take_focus()

    def _filtered(self, entry):
        if self.view.filter != entry.get_text():
            self.view.filter = entry.get_text()
            self.view.arrange()
            self.status.set_text(self.view.summary())
