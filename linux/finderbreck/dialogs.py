"""The windows that ask something: connect, conflicts, rename, find, permissions, preferences."""
import hashlib
import os
import stat
from gi.repository import Adw, Gdk, Gio, GLib, GObject, Gtk, Pango
from . import theme
from .background import work
from .core import ops, rename, search, servers
from .items import NOFOLLOW, date_text, size_text
from .settings import settings


def ask(window, title, text, choices, done, destructive=None, default=None, extra=None):
    """choices: [(id, label)]. done(id), with "cancel" for Escape."""
    dialog = Adw.AlertDialog(heading=title, body=text, close_response="cancel")
    for key, name in choices:
        dialog.add_response(key, name)
    if destructive:
        dialog.set_response_appearance(destructive, Adw.ResponseAppearance.DESTRUCTIVE)
    if destructive and not default:
        dialog.set_default_response("cancel")  # A stray Enter must never delete anything.
    if default:
        dialog.set_default_response(default)
        if default != destructive:
            dialog.set_response_appearance(default, Adw.ResponseAppearance.SUGGESTED)
    if extra:
        dialog.set_extra_child(extra)
    dialog.connect("response", lambda _d, key: done(key))
    dialog.present(window)
    return dialog


def ask_name(window, title, name, action, done, stem_only=True, check=None):
    entry = Gtk.Entry(text=name, activates_default=True, width_chars=34)
    problem = Gtk.Label(css_classes=["bad", "caption"], xalign=0, visible=False)
    box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
    box.append(entry)
    box.append(problem)
    dialog = ask(window, title, "", [("cancel", "Cancel"), ("ok", action)], lambda key: key == "ok" and done(entry.get_text()), default="ok", extra=box)

    def changed(*_):
        new = entry.get_text()
        reason = rename.problems([name], [new], []).get(0) or (check(new) if check and new != name else None)
        problem.set_text(reason or "")
        problem.set_visible(bool(reason))
        dialog.set_response_enabled("ok", not reason)
    entry.connect("changed", changed)
    dialog.set_focus(entry)
    from .core.paths import split_name
    fresh = [True]

    def select():
        """Keeps the extension out of the selection. The dialog selects everything as it opens, so this waits for that."""
        if fresh:
            fresh.clear()
            entry.select_region(0, len(split_name(name)[0]) if stem_only else -1)
        return False
    focus = Gtk.EventControllerFocus()
    focus.connect("enter", lambda *_: GLib.idle_add(select))
    entry.add_controller(focus)
    return dialog


def conflict(window, job, source, existing, folders, answer):
    """answer(choice, for_all)."""
    def facts(file):
        try:
            info = file.query_info("standard::size,standard::type,time::modified", NOFOLLOW, None)
            when = date_text(info.get_attribute_uint64("time::modified"), True)
            return when if info.get_file_type() == Gio.FileType.DIRECTORY else f"{size_text(info.get_size())}, {when}"
        except GLib.Error:
            return "—"
    name, box = ops.label(source), Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
    for title, file in (("Already there", existing), ("Coming in", source)):
        row = Gtk.Box(orientation=Gtk.Orientation.VERTICAL)
        row.append(Gtk.Label(label=title, xalign=0, css_classes=["heading"]))
        row.append(Gtk.Label(label=facts(file), xalign=0, css_classes=["dim", "caption"]))
        box.append(row)
    always = Gtk.CheckButton(label="Do this for all the others too", margin_top=6)
    if len(job.sources) > 1 or not existing.get_parent().equal(job.dest):  # Or part of a folder being merged.
        box.append(always)
    trash = existing.is_native()
    choices = [("stop", "Stop"), ("skip", "Skip"), ("both", "Keep Both")] + ([("merge", "Merge")] if folders else []) + [("replace", "Replace")]
    text = ("Merging adds what’s missing and keeps the files already there. " if folders else "") + ("Replacing moves the old one to the Trash." if trash else "Replacing deletes the old one, because this server has no Trash.")
    dialog = ask(window, f"“{name}” is already in “{ops.label(existing.get_parent())}”", text, choices, lambda key: answer("stop" if key == "cancel" else key, always.get_active()), destructive="replace", default="both", extra=box)
    dialog.set_prefer_wide_layout(True)


class Connect(Adw.Dialog):
    def __init__(self, window, address=""):
        super().__init__(title="Connect to Server", content_width=470)
        self.add_css_class("fb")
        self.window, self.busy = window, False
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10, margin_start=18, margin_end=18, margin_top=6, margin_bottom=18)
        self.entry = Gtk.Entry(text=address, placeholder_text="smb://server or smb://server/folder")
        self.entry.connect("activate", lambda *_: self.connect_to(self.entry.get_text()))
        self.entry.connect("changed", lambda *_: self.go.set_sensitive(bool(self.entry.get_text().strip())))
        box.append(self.entry)
        box.append(Gtk.Label(label="Works with Samba on Linux, Windows, Macs and NAS drives. A name on its own is fine, like “danlinux”. For SSH, use sftp://server.", wrap=True, xalign=0, css_classes=["dim", "caption"]))
        self.problem = Gtk.Label(wrap=True, xalign=0, css_classes=["bad"], visible=False)
        box.append(self.problem)
        self.list = Gtk.ListBox(css_classes=["boxed-list"], selection_mode=Gtk.SelectionMode.NONE)
        self.head = Gtk.Label(label="Recent and nearby", xalign=0, css_classes=["heading"], margin_top=6, visible=False)
        box.append(self.head)
        rows = Gtk.ScrolledWindow(child=self.list, propagate_natural_height=True, max_content_height=260, hscrollbar_policy=Gtk.PolicyType.NEVER)
        self.head.bind_property("visible", rows, "visible", GObject.BindingFlags.SYNC_CREATE)
        box.append(rows)
        row = Gtk.Box(spacing=8, margin_top=4)
        self.spinner = Adw.Spinner(visible=False)
        self.state = Gtk.Label(xalign=0, hexpand=True, css_classes=["dim"])
        cancel = Gtk.Button(label="Cancel")
        cancel.connect("clicked", lambda *_: self.close())
        self.go = Gtk.Button(label="Connect", css_classes=["suggested-action"], sensitive=bool(address))
        self.go.connect("clicked", lambda *_: self.connect_to(self.entry.get_text()))
        for widget in (self.spinner, self.state, cancel, self.go):
            row.append(widget)
        box.append(row)
        view = Adw.ToolbarView(content=box)
        view.add_top_bar(Adw.HeaderBar())
        self.set_child(view)
        self.set_focus(self.entry)
        for uri in settings["servers"]:
            self._add(servers.display(uri), uri, True)
        self.cancel = Gio.Cancellable()
        self.connect("closed", lambda *_: self.cancel.cancel())
        self._nearby()

    def _add(self, name, uri, recent=False):
        row = Adw.ActionRow(title=GLib.markup_escape_text(name), subtitle=GLib.markup_escape_text(Gio.File.new_for_uri(uri).get_parse_name()), activatable=True)
        row.add_prefix(Gtk.Image(icon_name="document-open-recent-symbolic" if recent else "network-server-symbolic"))
        if recent:
            forget = Gtk.Button(icon_name="window-close-symbolic", tooltip_text="Forget", css_classes=["flat"], valign=Gtk.Align.CENTER)
            forget.connect("clicked", lambda *_: (settings.__setitem__("servers", [u for u in settings["servers"] if u != uri]), self.list.remove(row)))
            row.add_suffix(forget)
        row.connect("activated", lambda *_: (self.entry.set_text(Gio.File.new_for_uri(uri).get_parse_name()), self.connect_to(uri)))
        self.list.append(row)
        self.head.set_visible(True)

    def _nearby(self):
        from .items import read_folder

        def done(items, _error):
            for item in items or []:
                if item.target and item.target.startswith(("smb://", "sftp://", "nfs://", "afp://")) and not self.cancel.is_cancelled():
                    self._add(item.display, item.target)
        work(lambda: read_folder(Gio.File.new_for_uri("network:///"), self.cancel), done)

    def connect_to(self, text):
        if self.busy:
            return
        try:
            uri = servers.parse(text)
        except ValueError as error:
            self._say(str(error))
            return
        self.busy = True
        self._say("")
        self.spinner.set_visible(True)
        self.state.set_text("Connecting…")
        self.go.set_sensitive(False)
        file = Gio.File.new_for_uri(uri)

        def done(problem):
            self.busy = False
            self.spinner.set_visible(False)
            self.state.set_text("")
            self.go.set_sensitive(True)
            if self.cancel.is_cancelled():
                return
            if problem:
                self._say(friendly(problem, uri))
                return
            settings.remember("servers", uri, 12)
            self.close()
            self.window.view.go(file)
        self.window.mount(file, done, self.cancel)

    def _say(self, text):
        self.problem.set_text(text)
        self.problem.set_visible(bool(text))


def friendly(error, uri):
    host = servers.display(uri).split(" on ")[-1]
    E = Gio.IOErrorEnum
    if ops.failed_with(error, E.FAILED_HANDLED, E.CANCELLED):
        return ""
    if ops.failed_with(error, E.PERMISSION_DENIED):
        return f"“{host}” didn’t let you in. Check the name and password."
    if ops.failed_with(error, E.HOST_NOT_FOUND, E.HOST_UNREACHABLE, E.TIMED_OUT, E.CONNECTION_REFUSED, E.NETWORK_UNREACHABLE):
        return f"Couldn’t reach “{host}”. Check its name, and that it’s on and on this network."
    if ops.failed_with(error, E.NOT_SUPPORTED):
        return f"This computer doesn’t have what’s needed for {uri.partition('://')[0]}:// addresses."
    return f"Couldn’t connect to “{host}”. {ops.explain(error)}"


class BatchRename(Adw.Dialog):
    def __init__(self, window, items, existing, done):
        super().__init__(title=f"Rename {len(items)} Items", content_width=620, content_height=560)
        self.add_css_class("fb")
        self.items, self.existing, self.done = items, existing, done
        page = Adw.PreferencesGroup()
        self.base = Adw.EntryRow(title="New name for all (leave empty to keep each one’s own)")
        self.find, self.replace = Adw.EntryRow(title="Find"), Adw.EntryRow(title="Replace with")
        self.prefix, self.suffix = Adw.EntryRow(title="Add before"), Adw.EntryRow(title="Add after")
        self.case = Adw.ComboRow(title="Capitals", model=Gtk.StringList.new(["Leave as they are", "lowercase", "UPPERCASE", "Title Case", "words-with-dashes"]))
        self.number = Adw.SwitchRow(title="Number them", active=False)
        for row in (self.base, self.find, self.replace, self.prefix, self.suffix):
            row.connect("changed", lambda *_: self.preview())
            page.add(row)
        self.case.connect("notify::selected", lambda *_: self.preview())
        self.number.connect("notify::active", lambda *_: self.preview())
        page.add(self.case)
        page.add(self.number)
        self.lines = Gtk.ListBox(css_classes=["boxed-list"], selection_mode=Gtk.SelectionMode.NONE, margin_top=12)
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, margin_start=16, margin_end=16, margin_bottom=16)
        box.append(page)
        box.append(self.lines)
        self.connect("map", lambda *_: GLib.idle_add(lambda: self.base.grab_focus() and False))
        header = Adw.HeaderBar(show_end_title_buttons=False, show_start_title_buttons=False)
        cancel = Gtk.Button(label="Cancel")
        cancel.connect("clicked", lambda *_: self.close())
        self.go = Gtk.Button(label="Rename", css_classes=["suggested-action"])
        self.go.connect("clicked", lambda *_: (self.close(), self.done(self.names)))
        header.pack_start(cancel)
        header.pack_end(self.go)
        view = Adw.ToolbarView(content=Gtk.ScrolledWindow(child=box))
        view.add_top_bar(header)
        self.set_child(view)
        self.preview()

    def preview(self):
        old = [i.name for i in self.items]
        self.names = rename.new_names(old, self.find.get_text(), self.replace.get_text(), self.prefix.get_text(), self.suffix.get_text(), ["keep", "lower", "upper", "title", "kebab"][self.case.get_selected()],
                                      self.number.get_active(), 1, self.base.get_text())
        wrong = rename.problems(old, self.names, self.existing)
        self.lines.remove_all()
        for index, (a, b) in enumerate(zip(old, self.names)):
            if index == 60:
                self.lines.append(Gtk.Label(label=f"and {len(old) - 60} more", css_classes=["dim"], margin_top=6, margin_bottom=6))
                break
            row = Gtk.Box(spacing=10, margin_start=12, margin_end=12, margin_top=6, margin_bottom=6, homogeneous=True)
            row.append(Gtk.Label(label=a, xalign=0, ellipsize=Pango.EllipsizeMode.MIDDLE, css_classes=["dim"]))
            row.append(Gtk.Label(label=b + (f"  ({wrong[index]})" if index in wrong else ""), xalign=0, ellipsize=Pango.EllipsizeMode.MIDDLE, css_classes=["bad"] if index in wrong else ["new-name"] if a != b else []))
            self.lines.append(row)
        self.go.set_sensitive(not wrong and old != self.names)


class Find(Adw.Dialog):
    """Find Files in the open folder and everything inside it."""
    KINDS = [("Anything", None), ("Folders", "folder"), ("Pictures", "image"), ("Videos", "video"), ("Music", "audio"), ("Documents", "document"), ("Archives", "archive")]
    DAYS = [("Any time", 0), ("Today", 1), ("Past week", 7), ("Past month", 30), ("Past year", 365)]

    def __init__(self, window, folder):
        super().__init__(title="Find Files", content_width=700, content_height=560)
        self.add_css_class("fb")
        self.window, self.root, self.token, self.wait = window, folder.get_path(), 0, 0
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8, margin_start=14, margin_end=14, margin_top=4, margin_bottom=12)
        self.name = Gtk.SearchEntry(placeholder_text="Name contains, or a pattern like *.pdf", hexpand=True)
        self.name.connect("stop-search", lambda *_: self.close())  # Escape
        self.text = Gtk.Entry(placeholder_text="Text inside the file", hexpand=True)
        self.kind = Gtk.DropDown.new_from_strings([k for k, _ in self.KINDS])
        self.days = Gtk.DropDown.new_from_strings([k for k, _ in self.DAYS])
        self.hidden = Gtk.CheckButton(label="Hidden files")
        self.name.connect("search-changed", lambda *_: self.soon())
        self.text.connect("changed", lambda *_: self.soon())
        for widget, signal in ((self.kind, "notify::selected"), (self.days, "notify::selected"), (self.hidden, "toggled")):
            widget.connect(signal, lambda *_: self.soon())
        box.append(self.name)
        row = Gtk.Box(spacing=8)
        for widget in (self.text, self.kind, self.days, self.hidden):
            row.append(widget)
        box.append(row)
        self.model = Gtk.StringList()
        self.details = {}
        factory = Gtk.SignalListItemFactory()
        factory.connect("setup", self._setup)
        factory.connect("bind", self._bind)
        self.list = Gtk.ListView(model=Gtk.SingleSelection(model=self.model), factory=factory)
        self.list.connect("activate", lambda _v, n: self._reveal(self.model.get_string(n)))
        box.append(Gtk.ScrolledWindow(child=self.list, vexpand=True, css_classes=["card"]))
        self.state = Gtk.Label(label="Double-click a result to show it in its folder.", xalign=0, css_classes=["dim", "caption"])
        box.append(self.state)
        view = Adw.ToolbarView(content=box)
        header = Adw.HeaderBar(title_widget=Adw.WindowTitle(title="Find Files", subtitle="In " + (self.root or folder.get_parse_name())))
        view.add_top_bar(header)
        self.set_child(view)
        self.set_focus(self.name)
        self.connect("closed", lambda *_: setattr(self, "token", self.token + 1))

    def _setup(self, _factory, cell):
        box, words = Gtk.Box(spacing=10, margin_top=4, margin_bottom=4), Gtk.Box(orientation=Gtk.Orientation.VERTICAL, hexpand=True)
        box.icon, box.name, box.where, box.size = Gtk.Image(pixel_size=24), Gtk.Label(xalign=0, ellipsize=Pango.EllipsizeMode.MIDDLE), Gtk.Label(xalign=0, ellipsize=Pango.EllipsizeMode.START, css_classes=["dim", "caption"]), Gtk.Label(css_classes=["dim", "caption"])
        words.append(box.name)
        words.append(box.where)
        for widget in (box.icon, words, box.size):
            box.append(widget)
        cell.set_child(box)

    def _bind(self, _factory, cell):
        box, path = cell.get_child(), cell.get_item().get_string()
        info = self.details[path]
        box.name.set_text(os.path.basename(path))
        box.where.set_text(os.path.dirname(path))
        if stat.S_ISDIR(info.st_mode):
            box.icon.set_from_paintable(theme.folder_texture(64))
        else:
            box.icon.set_from_gicon(Gio.content_type_get_icon(Gio.content_type_guess(path, None)[0]))
        box.size.set_text(date_text(info.st_mtime) + ("" if stat.S_ISDIR(info.st_mode) else "   " + size_text(info.st_size)))

    def _reveal(self, path):
        self.close()
        file = Gio.File.new_for_path(path)
        self.window.view.go(file.get_parent(), [file.get_basename()])

    def soon(self):
        self.token += 1
        if self.wait:
            GLib.source_remove(self.wait)
        self.wait = GLib.timeout_add(250, self.run)

    def run(self):
        self.wait, token = 0, self.token
        self.model.splice(0, self.model.get_n_items(), [])
        self.details = {}
        name, text, kind, days = self.name.get_text(), self.text.get_text().strip(), self.KINDS[self.kind.get_selected()][1], self.DAYS[self.days.get_selected()][1]
        if not name.strip() and not text and not kind and not days or not self.root:
            self.state.set_text("" if self.root else "This place can’t be searched.")
            return False
        self.state.set_text("Looking…")
        hidden = self.hidden.get_active()

        def add(batch, last, full):
            if token != self.token:
                return False
            self.details.update(batch)
            self.model.splice(self.model.get_n_items(), 0, [path for path, _ in batch])
            count = self.model.get_n_items()
            self.state.set_text(f"{count:,} found" + (", showing the first 5,000" if full else "" if last else " so far…"))
            return False

        def look():
            batch, count, sent = [], 0, GLib.get_monotonic_time()
            for found in search.search(self.root, name, kind, text, days, hidden=hidden, stop=lambda: token != self.token):
                batch.append(found)
                count += 1
                if GLib.get_monotonic_time() - sent > 120_000 or count == 5000:
                    GLib.idle_add(add, batch, False, count == 5000)
                    batch, sent = [], GLib.get_monotonic_time()
                if count == 5000:
                    return
            GLib.idle_add(add, batch, True, False)
        work(look)
        return False


def permissions(window, items, done):
    """Read, write and run for owner, group and everyone else."""
    grid = Gtk.Grid(row_spacing=8, column_spacing=18, halign=Gtk.Align.CENTER)
    for column, title in enumerate(("Read", "Change", "Run")):
        grid.attach(Gtk.Label(label=title, css_classes=["heading"]), column + 1, 0, 1, 1)
    checks = {}
    for row, (title, shift) in enumerate((("Owner", 6), ("Group", 3), ("Everyone else", 0))):
        grid.attach(Gtk.Label(label=title, xalign=0), 0, row + 1, 1, 1)
        for column, bit in enumerate((4, 2, 1)):
            mask = bit << shift
            on = [bool(i.mode & mask) for i in items]
            check = Gtk.CheckButton(active=all(on), inconsistent=any(on) and not all(on), halign=Gtk.Align.CENTER)
            check.connect("toggled", lambda c: c.set_inconsistent(False))
            grid.attach(check, column + 1, row + 1, 1, 1)
            checks[mask] = check
    note = Gtk.Label(label="For a folder, Run means being able to open it." if any(i.is_dir for i in items) else "Run lets a program or script start.", css_classes=["dim", "caption"])
    box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12)
    box.append(grid)
    box.append(note)

    def answer(key):
        if key != "ok":
            return
        problems = []
        for item in items:
            mode = stat.S_IMODE(item.mode)
            for mask, check in checks.items():
                if not check.get_inconsistent():
                    mode = mode | mask if check.get_active() else mode & ~mask
            try:
                os.chmod(item.file.get_path(), mode)
            except OSError as error:
                problems.append(f"{item.display}: {error.strerror}")
        done(problems)
    ask(window, f"Permissions for {'“' + items[0].display + '”' if len(items) == 1 else str(len(items)) + ' items'}", "", [("cancel", "Cancel"), ("ok", "Apply")], answer, default="ok", extra=box)


def checksum(window, item):
    label = Gtk.Label(label="Working…", selectable=True, wrap=True, wrap_mode=Pango.WrapMode.CHAR, css_classes=["monospace"])
    stopped = []

    def add_up():
        total = hashlib.sha256()
        with open(item.file.get_path(), "rb") as handle:
            while chunk := handle.read(1 << 20):
                if stopped:
                    return ""
                total.update(chunk)
        return total.hexdigest()
    ask(window, "SHA-256 checksum", item.display, [("cancel", "Close"), ("copy", "Copy")], lambda key: (stopped.append(1), key == "copy" and window.get_clipboard().set(label.get_text())), default="copy", extra=label)
    work(add_up, lambda text, error: label.set_text(text or ops.explain(error or "")))


def preferences(app, window):
    page = Adw.PreferencesPage()
    look = Adw.PreferencesGroup(title="Appearance")
    schemes = ["dark", "light", "system"]
    scheme = Adw.ComboRow(title="Theme", model=Gtk.StringList.new(["Dark", "Light", "Same as the desktop"]), selected=schemes.index(settings["scheme"]))
    scheme.connect("notify::selected", lambda r, _: settings.__setitem__("scheme", schemes[r.get_selected()]))
    names = list(theme.ACCENTS)
    color = Adw.ComboRow(title="Color", subtitle="For folders and what’s selected", model=Gtk.StringList.new(names), selected=names.index(settings["accent"]) if settings["accent"] in names else 0)
    color.connect("notify::selected", lambda r, _: settings.__setitem__("accent", names[r.get_selected()]))
    look.add(scheme)
    look.add(color)
    files = Adw.PreferencesGroup(title="Files")
    for title, subtitle, key in (("Show hidden files", "Names that start with a dot", "hidden"), ("Reopen tabs from last time", "", "restore")):
        row = Adw.SwitchRow(title=title, subtitle=subtitle, active=settings[key])
        row.connect("notify::active", lambda r, _, k=key: settings.__setitem__(k, r.get_active()))
        files.add(row)
    folder = Gio.AppInfo.get_default_for_type("inode/directory", False)
    main = Adw.SwitchRow(title="Open folders with FinderBreck", subtitle="When another program opens a folder", active=bool(folder and folder.get_id() == app.get_application_id() + ".desktop"))

    def change(row, _):
        wanted = app.get_application_id() + ".desktop" if row.get_active() else "org.gnome.Nautilus.desktop"
        info = next((a for a in Gio.AppInfo.get_all() if a.get_id() == wanted), None)
        if info:
            info.set_as_default_for_type("inode/directory")
    main.connect("notify::active", change)
    files.add(main)
    page.add(look)
    page.add(files)
    dialog = Adw.PreferencesDialog(content_width=520)
    dialog.add(page)
    dialog.present(window)


def shortcuts(window, groups):
    box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=16, margin_start=18, margin_end=18, margin_bottom=18)
    for title, rows in groups:
        group = Adw.PreferencesGroup(title=title)
        for name, keys in rows:
            row = Adw.ActionRow(title=name)
            row.add_suffix(Gtk.Label(label=keys, css_classes=["keycap"]))
            group.add(row)
        box.append(group)
    view = Adw.ToolbarView(content=Gtk.ScrolledWindow(child=box))
    view.add_top_bar(Adw.HeaderBar())
    Adw.Dialog(title="Keyboard Shortcuts", content_width=460, content_height=620, child=view).present(window)
