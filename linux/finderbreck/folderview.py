"""The contents of one tab: a folder as a list or as icons."""
import os
from gi.repository import Adw, Gdk, Gio, GLib, GObject, Gtk, Pango
from . import theme
from .background import work
from .core import ops, servers
from .items import Item, date_text, is_local, place_name, read_folder, size_text, sort_items
from .settings import settings

E = Gio.IOErrorEnum
COPY, MOVE = Gdk.DragAction.COPY, Gdk.DragAction.MOVE


def same_place(a, b):
    """Whether moving between two files is a rename rather than a copy."""
    if a.is_native() and b.is_native():
        try:
            return os.lstat(a.get_path()).st_dev == os.stat(b.get_path()).st_dev
        except OSError:
            return False
    key = lambda f: "/".join(f.get_uri().split("/")[:4])
    return not a.is_native() and not b.is_native() and key(a) == key(b)


class FolderView(Gtk.Box):
    __gsignals__ = {"changed": (GObject.SignalFlags.RUN_FIRST, None, ()), "selected": (GObject.SignalFlags.RUN_FIRST, None, ()), "focused": (GObject.SignalFlags.RUN_FIRST, None, ())}

    def __init__(self, window, folder):
        super().__init__(orientation=Gtk.Orientation.VERTICAL, hexpand=True, vexpand=True, css_classes=["files"])
        self.window, self.folder, self.history, self.future = window, folder, [], []
        self.items, self.filter, self.wanted, self.loading, self.problem = [], "", None, False, None
        self.generation, self.monitor, self.typed, self.typed_at, self.cancel, self._reload = 0, None, "", 0, None, 0
        self.sort, self.descending, self.mode = settings["sort"], settings["descending"], settings["view"]
        self.cells = {}
        self.store = Gio.ListStore(item_type=Item)
        self.model = Gtk.MultiSelection.new(self.store)
        self.model.connect("selection-changed", lambda *_: self.emit("selected"))
        self.stack = Gtk.Stack(vexpand=True)
        self.append(self.stack)
        self.list, self.grid, self.scrolled = self._make_list(), self._make_grid(), {}
        for name, view in (("list", self.list), ("icons", self.grid)):
            view.connect("activate", self._activated)
            self.scrolled[name] = Gtk.ScrolledWindow(child=view, vexpand=True)
            self.stack.add_named(self._fit(self.scrolled[name]) if name == "list" else self.scrolled[name], name)
        self.page = Adw.StatusPage(vexpand=True)
        self.stack.add_named(self.page, "page")
        self.stack.add_named(Adw.Spinner(halign=Gtk.Align.CENTER, valign=Gtk.Align.CENTER, width_request=36, height_request=36), "busy")
        self._gestures()
        self.load()

    # Building the two views

    def _make_list(self):
        view = Gtk.ColumnView(model=self.model, enable_rubberband=True, show_row_separators=False)
        self.columns = {}
        for key, title, width in (("name", "Name", 0), ("size", "Size", 92), ("modified", "Modified", 158), ("kind", "Kind", 150)):
            factory = Gtk.SignalListItemFactory()
            factory.connect("setup", self._setup_name if key == "name" else self._setup_text, key)
            factory.connect("bind", self._bind, key)
            factory.connect("unbind", self._unbind)
            column = Gtk.ColumnViewColumn(title=title, factory=factory, resizable=True, expand=key == "name", sorter=Gtk.StringSorter())
            if width:
                column.set_fixed_width(width)
            view.append_column(column)
            self.columns[key] = column
        view.sort_by_column(self.columns[self.sort], Gtk.SortType.DESCENDING if self.descending else Gtk.SortType.ASCENDING)
        view.get_sorter().connect("changed", self._sorted)
        return view

    def _make_grid(self):
        factory = Gtk.SignalListItemFactory()
        factory.connect("setup", self._setup_icon)
        factory.connect("bind", self._bind, "icon")
        factory.connect("unbind", self._unbind)
        return Gtk.GridView(model=self.model, factory=factory, enable_rubberband=True, max_columns=30, min_columns=1)

    def _setup_name(self, _factory, cell, _key):
        box = Gtk.Box(spacing=8)
        box.picture = Gtk.Image(pixel_size=22)
        box.label = Gtk.Label(xalign=0, ellipsize=Pango.EllipsizeMode.MIDDLE, hexpand=True)
        box.link = Gtk.Image(icon_name="emblem-symbolic-link-symbolic", pixel_size=11, css_classes=["dim"], visible=False)
        for child in (box.picture, box.label, box.link):
            box.append(child)
        self._make_live(box, cell)

    def _setup_text(self, _factory, cell, key):
        label = Gtk.Label(xalign=1 if key == "size" else 0, ellipsize=Pango.EllipsizeMode.END, css_classes=["dim", "numeric"])
        self._make_live(label, cell, drag=False)

    def _setup_icon(self, _factory, cell):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=5, width_request=settings["icon_size"] + 34)
        box.picture = Gtk.Image(pixel_size=settings["icon_size"])
        box.label = Gtk.Label(ellipsize=Pango.EllipsizeMode.MIDDLE, lines=2, wrap=True, wrap_mode=Pango.WrapMode.WORD_CHAR, justify=Gtk.Justification.CENTER, max_width_chars=14)
        box.append(box.picture)
        box.append(box.label)
        self._make_live(box, cell)

    def _make_live(self, widget, cell, drag=True):
        """Right-click everywhere; dragging from the name and dropping onto folders."""
        widget.cell = cell
        cell.set_child(widget)
        click = Gtk.GestureClick(button=3)
        click.connect("pressed", lambda g, _n, x, y: self._right_click(g, widget, x, y))
        widget.add_controller(click)
        middle = Gtk.GestureClick(button=2)
        middle.connect("pressed", lambda *_: widget.cell.get_item().is_dir and self.window.open_tab(widget.cell.get_item().place, False))
        widget.add_controller(middle)
        if drag:
            source = Gtk.DragSource(actions=COPY | MOVE)
            source.connect("prepare", lambda s, *_: self._drag(s, widget))
            widget.add_controller(source)
        accept_files(widget, lambda: widget.cell.get_item().place if widget.cell.get_item() and widget.cell.get_item().is_dir else None, self.window)

    def _bind(self, _factory, cell, key):
        item, widget = cell.get_item(), cell.get_child()
        if key in ("size", "modified", "kind"):
            widget.set_text({"size": "—" if item.is_dir else size_text(item.size), "modified": date_text(item.modified), "kind": item.kind}[key])
            return
        widget.label.set_text(item.display)
        if key == "icon":
            widget.set_tooltip_text(item.display)
        else:
            widget.link.set_visible(bool(item.link))
        self._look(widget, item)
        self.cells[widget] = item
        self._picture(widget.picture, item)
        texture = theme.thumbnail(item, lambda t: self.cells.get(widget) is item and self._show(widget.picture, t))
        if texture:
            self._show(widget.picture, texture)

    def _look(self, widget, item):
        for name, on in (("ghost", item.hidden), ("cut", item.uri in self.window.app.cut)):
            (widget.add_css_class if on else widget.remove_css_class)(name)

    def restyle(self):
        for widget, item in self.cells.items():
            self._look(widget, item)

    def _show(self, image, texture):
        image.set_from_paintable(texture)
        image.add_css_class("thumb")

    def _picture(self, image, item):
        image.remove_css_class("thumb")
        if item.is_dir:
            image.set_from_paintable(theme.folder_texture(128, item.kind == "Shared Folder"))
        elif item.icon:
            image.set_from_gicon(item.icon)
        else:
            image.set_from_icon_name("text-x-generic")

    def _unbind(self, _factory, cell, *_):
        self.cells.pop(cell.get_child(), None)

    def redraw(self):
        """After a change of color, icon size or clipboard."""
        chosen, view = [i.name for i in self.selection()], self.scrolled["icons"]
        self.grid = self._make_grid()
        self.grid.connect("activate", self._activated)
        view.set_child(self.grid)
        items = list(self.store)
        self.store.remove_all()
        self.store.splice(0, 0, items)
        self.select(chosen, focus=False)

    # Mouse and keyboard

    def _gestures(self):
        click = Gtk.GestureClick(button=3)
        click.connect("pressed", lambda g, _n, x, y: self._right_click(g, None, x, y))
        self.stack.add_controller(click)
        blank = Gtk.GestureClick(button=1, propagation_phase=Gtk.PropagationPhase.CAPTURE)
        blank.connect("pressed", lambda *_: self.emit("focused"))
        self.stack.add_controller(blank)
        focus = Gtk.EventControllerFocus()
        focus.connect("enter", lambda *_: self.emit("focused"))
        self.add_controller(focus)
        zoom = Gtk.EventControllerScroll(flags=Gtk.EventControllerScrollFlags.VERTICAL, propagation_phase=Gtk.PropagationPhase.CAPTURE)
        zoom.connect("scroll", self._zoom)
        self.stack.add_controller(zoom)
        # Only while the files have the keyboard, so typing in a text field keeps its own Delete, Copy and Space.
        keys = Gtk.ShortcutController(propagation_phase=Gtk.PropagationPhase.CAPTURE)
        for trigger, action in {"Delete": "trash", "<Shift>Delete": "delete", "<Control>c": "copy", "<Control>x": "cut", "<Control>v": "paste", "<Control>a": "select-all", "<Control><Shift>a": "select-none",
                                "F2": "rename", "space": "quick-look", "BackSpace": "up", "<Control>i": "properties", "<Alt>Return": "properties", "<Control>d": "duplicate", "<Control>z": "undo",
                                "<Control>Return": "open-tab", "Menu": "menu", "<Shift>F10": "menu"}.items():
            keys.add_shortcut(Gtk.Shortcut.new(Gtk.ShortcutTrigger.parse_string(trigger), Gtk.NamedAction.new("win." + action)))
        self.stack.add_controller(keys)
        typing = Gtk.EventControllerKey(propagation_phase=Gtk.PropagationPhase.CAPTURE)  # Added last, so it runs before the keys above.
        typing.connect("key-pressed", self._typed)
        self.stack.add_controller(typing)
        accept_files(self.stack, lambda: self.folder, self.window)

    def _zoom(self, controller, _dx, dy):
        if not controller.get_current_event_state() & Gdk.ModifierType.CONTROL_MASK:
            return False
        self.window.zoom(-1 if dy > 0 else 1)
        return True

    def _typed(self, _controller, keyval, _code, state):
        """Selects the file whose name starts with what's typed. A space counts once part of a name with one is typed."""
        if keyval in range(Gdk.KEY_Shift_L, Gdk.KEY_Hyper_R + 1):
            return False
        now = GLib.get_monotonic_time()
        if now - self.typed_at > 900_000:
            self.typed = ""
        letter = chr(Gdk.keyval_to_unicode(keyval)) if Gdk.keyval_to_unicode(keyval) else ""
        if keyval == Gdk.KEY_Escape:
            self.model.unselect_all()
            return True
        spaced = letter == " " and self.typed and any(i.display.lower().startswith(self.typed + " ") for i in self.store)
        if not letter.isprintable() or not (letter.strip() or spaced) or state & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.ALT_MASK | Gdk.ModifierType.SUPER_MASK):
            self.typed = ""  # Any other key ends the name.
            return False
        self.typed += letter.lower()
        self.typed_at = now
        for position, item in enumerate(self.store):
            if item.display.lower().startswith(self.typed):
                self._scroll(position)
                break
        return True

    def _right_click(self, gesture, widget, x, y):
        gesture.set_state(Gtk.EventSequenceState.CLAIMED)
        self.emit("focused")
        source = widget or self.stack
        if widget:
            position = widget.cell.get_position()
            if not self.model.is_selected(position):
                self.model.select_item(position, True)
        else:
            self.model.unselect_all()
        self.window.show_menu(source, x, y)

    def _drag(self, source, widget):
        position, item = widget.cell.get_position(), widget.cell.get_item()
        if not self.model.is_selected(position):
            self.model.select_item(position, True)
        files = [i.file for i in self.selection()]
        source.set_icon(widget.picture.get_paintable() or theme.folder_texture(64) if item.is_dir else Gtk.IconTheme.get_for_display(self.get_display()).lookup_by_gicon(
            item.icon or Gio.ThemedIcon.new("text-x-generic"), 48, 1, Gtk.TextDirection.NONE, Gtk.IconLookupFlags.PRELOAD), 8, 8)
        return Gdk.ContentProvider.new_for_value(GObject.Value(Gdk.FileList, Gdk.FileList.new_from_list(files)))

    def _activated(self, _view, position):
        chosen = self.selection()
        item = self.store[position]
        self.window.open_items(chosen if item in chosen else [item])

    def _sorted(self, sorter, _change):
        column = sorter.get_primary_sort_column()
        if column is None:
            return
        self.sort = next(k for k, c in self.columns.items() if c == column)
        self.descending = sorter.get_primary_sort_order() == Gtk.SortType.DESCENDING
        settings["sort"], settings["descending"] = self.sort, self.descending
        self.arrange()

    def sort_by(self, key):
        descending = self.sort == key and not self.descending
        self.list.sort_by_column(self.columns[key], Gtk.SortType.DESCENDING if descending else Gtk.SortType.ASCENDING)

    def _fit(self, view):
        """Drops Kind, then Modified, then Size when the pane is narrow, so names stay readable."""
        holder = Adw.BreakpointBin(child=view, width_request=200, height_request=120)
        for width, dropped in ((620, ("kind",)), (450, ("kind", "modified")), (310, ("kind", "modified", "size"))):
            point = Adw.Breakpoint.new(Adw.BreakpointCondition.parse(f"max-width: {width}px"))
            for key in dropped:
                point.add_setter(self.columns[key], "visible", False)
            holder.add_breakpoint(point)
        return holder

    # What is selected

    def selection(self):
        chosen = self.model.get_selection()
        return [self.store[chosen.get_nth(n)] for n in range(chosen.get_size())]

    def select(self, names, focus=True):
        names, first = set(names), None
        self.model.unselect_all()
        for position, item in enumerate(self.store):
            if item.name in names:
                self.model.select_item(position, False)
                first = position if first is None else first
        if first is not None:
            self._scroll(first, focus, select=False)

    def _scroll(self, position, focus=True, select=True):
        flags = (Gtk.ListScrollFlags.FOCUS if focus else Gtk.ListScrollFlags.NONE) | (Gtk.ListScrollFlags.SELECT if select else Gtk.ListScrollFlags.NONE)
        if self.mode == "list":
            self.list.scroll_to(position, None, flags, None)
        else:
            self.grid.scroll_to(position, flags, None)

    def step(self, by):
        """Moves the selection, for Quick Look's arrow keys."""
        chosen = self.model.get_selection()
        position = (chosen.get_nth(0) if chosen.get_size() else -1) + by
        if 0 <= position < len(self.store):
            self._scroll(position, False)

    def take_focus(self):
        view = self.list if self.mode == "list" else self.grid
        if self.stack.get_visible_child_name() in ("list", "icons"):
            view.grab_focus()
        else:
            self.stack.set_focusable(True)
            self.stack.grab_focus()

    # Going places

    def go(self, folder, select=None, remember=True):
        if folder.equal(self.folder) and not self.problem:
            self.wanted = select
            self.load()
            return
        if remember:
            self.history.append(self.folder)
            self.future.clear()
        self.folder, self.filter, self.wanted, self.items = folder, "", select, []
        self.load(entering=True)

    def back(self):
        if self.history:
            self.future.append(self.folder)
            came = self.folder
            self.go(self.history.pop(), [came.get_basename()], False)

    def forward(self):
        if self.future:
            self.history.append(self.folder)
            self.go(self.future.pop(), None, False)

    def parent(self):
        if self.folder.get_uri().startswith(("smb://", "sftp://")) and self.folder.get_parent() is None:
            return None
        return self.folder.get_parent()

    def up(self):
        if above := self.parent():
            self.go(above, [self.folder.get_basename()])

    def load(self, entering=False, mounted=False):
        self.generation += 1
        token, folder = self.generation, self.folder
        if self.cancel:
            self.cancel.cancel()
        self.cancel = cancel = Gio.Cancellable()
        self.loading = True
        if entering:
            GLib.timeout_add(180, lambda: (token == self.generation and self.loading and self.stack.set_visible_child_name("busy")) and False)

        def done(items, error):
            if token != self.generation:
                return
            self.loading = False
            if error:
                self._failed(folder, error, mounted)
                return
            self.problem = None
            self.items = items
            self._watch()
            self.arrange()
            if self.window.pane_of(self) is self.window.active:
                settings.remember("recents", folder.get_uri(), 12) if folder.get_uri() != "trash:///" else None
            self.emit("changed")
        work(lambda: read_folder(folder, cancel), done)
        self.emit("changed")

    def _failed(self, folder, error, mounted):
        if ops.failed_with(error, E.NOT_MOUNTED, E.TIMED_OUT) and not mounted or ops.failed_with(error, E.NOT_MOUNTED) and not mounted:
            self.stack.set_visible_child_name("busy")
            self.window.mount(folder, lambda problem: folder.equal(self.folder) and (self._trouble(problem) if problem else self.load(True, True)))
            return
        if ops.failed_with(error, E.NOT_DIRECTORY) and folder.get_parent():
            self.folder = folder.get_parent()
            self.wanted = [folder.get_basename()]
            self.load(True)
            return
        self._trouble(error)

    def _trouble(self, error):
        self.problem, self.items = error, []
        self.store.remove_all()
        words = {E.PERMISSION_DENIED: ("You don’t have permission to see this folder", "changes-prevent-symbolic"), E.NOT_FOUND: ("This folder isn’t there anymore", "edit-find-symbolic"),
                 E.HOST_NOT_FOUND: ("Couldn’t find that server", "network-error-symbolic")}
        title, icon = next((v for k, v in words.items() if ops.failed_with(error, k)), ("Couldn’t open this", "dialog-warning-symbolic"))
        self._message(title, ops.explain(error), icon, True)
        self.emit("changed")

    def _message(self, title, text, icon, again=False):
        self.page.set_title(title)
        self.page.set_description(GLib.markup_escape_text(text) if text else None)
        self.page.set_icon_name(icon)
        button = None
        if again:
            button = Gtk.Button(label="Try Again", halign=Gtk.Align.CENTER, css_classes=["pill"])
            button.connect("clicked", lambda *_: self.load(True))
        self.page.set_child(button)
        self.stack.set_visible_child_name("page")

    def _watch(self):
        if self.monitor:
            self.monitor.cancel()
        try:
            self.monitor = self.folder.monitor_directory(Gio.FileMonitorFlags.WATCH_MOVES, None)
            self.monitor.connect("changed", lambda *_: self.reload_soon())
        except GLib.Error:
            self.monitor = None

    def reload_soon(self):
        if not self._reload:
            def now():
                self._reload = 0
                self.load()
            self._reload = GLib.timeout_add(200, now)

    def close(self):
        self.generation += 1
        if self.monitor:
            self.monitor.cancel()

    def arrange(self):
        """Filters and sorts what was read, changing only the rows that differ so the view doesn't jump."""
        words = self.filter.lower().split()
        shown = [i for i in self.items if (settings["hidden"] or not i.hidden) and all(w in i.display.lower() for w in words)]
        shown = sort_items(shown, self.sort, self.descending)
        old, wanted = list(self.store), self.wanted
        kept = {i.signature: i for i in old} if old and old[0].file.get_parent() and self.folder.equal(old[0].file.get_parent()) else {}
        shown = [kept.get(i.signature, i) for i in shown]
        chosen = {i.name for i in self.selection()} if kept else set()
        start = 0
        while start < min(len(old), len(shown)) and old[start] is shown[start]:
            start += 1
        end = 0
        while end < min(len(old), len(shown)) - start and old[-1 - end] is shown[-1 - end]:
            end += 1
        if len(old) != len(shown) or start < len(old):
            self.store.splice(start, len(old) - start - end, shown[start:len(shown) - end])
            if chosen and not wanted:
                self.model.unselect_all()
                for position, item in enumerate(self.store):
                    if item.name in chosen:
                        self.model.select_item(position, False)
        if shown:
            self.stack.set_visible_child_name(self.mode)
        elif words:
            self._message("Nothing matches", f"No names here contain “{self.filter}”.", "edit-find-symbolic")
        elif self.folder.get_uri() == "trash:///":
            self._message("The Trash is empty", "", "user-trash-symbolic")
        elif self.folder.get_uri().startswith("network://"):
            self._message("No servers found", "Servers that announce themselves appear here. You can still connect to one by name.", "network-workgroup-symbolic")
        else:
            self._message("This folder is empty", "Drop files here to add them." + (" Hidden files aren’t shown." if len(self.items) else ""), "folder-open-symbolic")
        if wanted:
            self.wanted = None
            GLib.idle_add(lambda: self.select(wanted, self.window.view is self) and False)
        self.emit("selected")

    def set_mode(self, mode):
        chosen = [i.name for i in self.selection()]
        self.mode = settings["view"] = mode
        if self.stack.get_visible_child_name() in ("list", "icons"):
            self.stack.set_visible_child_name(mode)
            GLib.idle_add(lambda: self.select(chosen) and False)
        self.emit("changed")

    def summary(self):
        chosen = self.selection()
        if self.loading and not self.items:
            return "Opening…"
        if chosen:
            size = sum(i.size for i in chosen if not i.is_dir)
            return f"{len(chosen)} of {len(self.store)} selected" + (f", {size_text(size)}" if size else "")
        count = len(self.store)
        return f"{count:,} item{'' if count == 1 else 's'}" + (f" matching “{self.filter}”" if self.filter else "")


def accept_files(widget, folder, window):
    """Lets files be dropped on `widget`. folder() is where they go, or None to pass the drop on to what is underneath."""
    target = Gtk.DropTarget(actions=COPY | MOVE, formats=Gdk.ContentFormats.new_for_gtype(Gdk.FileList), preload=True)

    def choose(files):
        place, offered = folder(), target.get_current_drop().get_actions()
        if place is None or place.get_uri().startswith("network:"):
            return Gdk.DragAction(0)
        if offered == COPY or offered == MOVE:
            return offered
        if place.get_uri() == "trash:///":
            return MOVE
        return MOVE if files and same_place(files[0], place) else COPY

    def motion(_target, *_):
        value = target.get_value()
        return choose(value.get_files() if value else None)

    def dropped(_target, value, *_):
        files, place = value.get_files(), folder()
        if not files or place is None:
            return False
        if place.get_uri() == "trash:///":
            window.trash(files)
            return True
        if all(f.get_parent() and f.get_parent().equal(place) for f in files) and choose(files) != COPY:
            return False
        window.transfer(files, place, choose(files) == MOVE)
        return True
    target.connect("accept", lambda _t, drop: folder() is not None and drop.get_formats().contain_gtype(Gdk.FileList))
    target.connect("enter", lambda *a: (widget.add_css_class("drop"), motion(*a))[1])
    target.connect("motion", motion)
    target.connect("leave", lambda *_: widget.remove_css_class("drop"))
    target.connect("drop", lambda *a: (widget.remove_css_class("drop"), dropped(*a))[1])
    widget.add_controller(target)
