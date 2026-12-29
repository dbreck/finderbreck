"""One row in a folder, and reading a folder into rows."""
import os
import time
from gi.repository import GLib, GObject, Gio

ATTRS = ("standard::name,standard::display-name,standard::type,standard::size,standard::content-type,standard::fast-content-type,standard::icon,standard::is-hidden,"
         "standard::is-backup,standard::is-symlink,standard::symlink-target,standard::target-uri,time::modified,unix::mode,thumbnail::path,trash::orig-path,trash::deletion-date")
NOFOLLOW = Gio.FileQueryInfoFlags.NOFOLLOW_SYMLINKS
FOLDERS = (Gio.FileType.DIRECTORY, Gio.FileType.MOUNTABLE, Gio.FileType.SHORTCUT)
_kinds = {}


def kind_name(content_type):
    if content_type not in _kinds:
        text = Gio.content_type_get_description(content_type) if content_type else "File"
        _kinds[content_type] = text[:1].upper() + text[1:]
    return _kinds[content_type]


def size_text(size):
    return GLib.format_size(size)


def date_text(stamp, full=False):
    if not stamp:
        return "—"
    when, now = time.localtime(stamp), time.localtime()
    clock = time.strftime("%I:%M %p", when).lstrip("0")
    if full:
        return time.strftime("%A, %B ", when) + f"{when.tm_mday}, {when.tm_year} at {clock}"
    days = (time.mktime(now[:3] + (0,) * 5 + (-1,)) - time.mktime(when[:3] + (0,) * 5 + (-1,))) / 86400
    if -.5 < days < .5:
        return "Today, " + clock
    if .5 <= days < 1.5:
        return "Yesterday, " + clock
    return time.strftime("%b ", when) + f"{when.tm_mday}, {when.tm_year}"


class Item(GObject.Object):
    def __init__(self, file, info):
        super().__init__()
        self.file, self.name = file, info.get_name()
        self.display = info.get_display_name() or self.name
        kind, has = info.get_file_type(), info.has_attribute  # Servers leave some of these out.
        self.link = info.get_symlink_target() if has("standard::is-symlink") and info.get_is_symlink() else None
        self.type = has("standard::content-type") and info.get_content_type() or info.get_attribute_string("standard::fast-content-type") or ""
        self.is_dir = kind in FOLDERS
        self.broken = kind == Gio.FileType.SYMBOLIC_LINK
        self.size, self.modified = info.get_size() if has("standard::size") else 0, info.get_attribute_uint64("time::modified")
        self.hidden = has("standard::is-hidden") and info.get_is_hidden() or has("standard::is-backup") and info.get_is_backup()
        self.mode = info.get_attribute_uint32("unix::mode")
        self.icon, self.thumb = info.get_icon() if has("standard::icon") else None, info.get_attribute_byte_string("thumbnail::path")
        self.target = info.get_attribute_string("standard::target-uri")
        self.original = info.get_attribute_byte_string("trash::orig-path")
        self.kind = "Folder" if kind == Gio.FileType.DIRECTORY else "Shared Folder" if self.is_dir else "Broken Link" if self.broken else kind_name(self.type)
        self.key = GLib.utf8_collate_key_for_filename(self.display.lower(), -1)
        self.uri = file.get_uri()

    @property
    def signature(self):
        return self.name, self.size, self.modified, self.mode, self.is_dir, self.link, self.type

    @property
    def place(self):
        """Where opening this leads: a share on a server points somewhere else."""
        return Gio.File.new_for_uri(self.target) if self.target else self.file


def read_folder(folder, cancellable=None):
    listing, out = folder.enumerate_children(ATTRS, Gio.FileQueryInfoFlags.NONE, cancellable), []
    try:
        while (info := listing.next_file(cancellable)) is not None:
            out.append(Item(folder.get_child(info.get_name()), info))
    finally:
        listing.close(None)
    return out


def sort_items(items, key, descending):
    keys = {"name": lambda i: i.key, "size": lambda i: (-1 if i.is_dir else i.size, i.key), "modified": lambda i: (i.modified, i.key), "kind": lambda i: (i.kind.lower(), i.key)}
    ordered = sorted(items, key=keys[key], reverse=descending)
    return [i for i in ordered if i.is_dir] + [i for i in ordered if not i.is_dir]


def is_local(file):
    return file.is_native()


def readable_path(file):
    """A path other programs can open. Files on servers have one through GNOME's /run/user/…/gvfs folder."""
    return file.get_path()


def copy_text(file, style):
    from .core import paths
    path = readable_path(file)
    return paths.format_path(path or file.get_uri(), style, uri=None if is_local(file) else file.get_parse_name())


def where(file):
    """An address to read, with real spaces instead of %20."""
    return file.get_parse_name() if file.is_native() else GLib.Uri.unescape_string(file.get_uri(), None) or file.get_uri()


def place_name(file):
    uri = file.get_uri()
    if uri == GLib.filename_to_uri(GLib.get_home_dir(), None):
        return "Home"
    if uri == "file:///":
        return "Computer"
    if uri == "trash:///":
        return "Trash"
    if uri.startswith("network://"):
        return "Network"
    if file.is_native():
        return os.path.basename(file.get_path())
    from .core.servers import display
    return display(uri).partition(" on ")[0] or uri
