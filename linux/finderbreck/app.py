"""Starts FinderBreck."""
import sys
from gi.repository import Adw, Gio, GLib, Gtk
from . import APP_ID, VERSION, theme
from .settings import settings
from .window import COMMANDS, Window


class App(Adw.Application):
    def __init__(self):
        super().__init__(application_id=APP_ID, flags=Gio.ApplicationFlags.HANDLES_OPEN)
        self.cut = set()
        self.set_option_context_parameter_string("[FOLDER…]")
        self.add_main_option("version", ord("v"), GLib.OptionFlags.NONE, GLib.OptionArg.NONE, "Show the version", None)
        self.add_main_option("new-window", ord("n"), GLib.OptionFlags.NONE, GLib.OptionArg.NONE, "Open a new window", None)
        self.connect("handle-local-options", lambda _a, o: self._options(o))

    def _options(self, options):
        if options.contains("version"):
            print("FinderBreck", VERSION)
            return 0
        if options.contains("new-window"):
            self.register(None)
            if self.get_is_remote():  # Already open: ask that one. Otherwise starting up opens a window anyway.
                self.activate_action("new-window", None)
                return 0
        return -1

    def do_startup(self):
        Adw.Application.do_startup(self)
        Gtk.Window.set_default_icon_name(APP_ID)
        fresh = Gio.SimpleAction.new("new-window", None)
        fresh.connect("activate", lambda *_: self.open_window())
        self.add_action(fresh)
        theme.apply()
        Adw.StyleManager.get_default().connect("notify::dark", lambda *_: theme.apply())
        for _, _, action, _, keys in COMMANDS:
            if keys:
                self.set_accels_for_action("win." + action, keys.split("|"))

    def do_activate(self):
        window = self.get_active_window()
        window.present() if window else self.open_window()

    def do_open(self, files, _count, _hint):
        """Folders open; for a file, its folder opens with the file selected."""
        for file in files:
            if file.is_native() and file.query_file_type(Gio.FileQueryInfoFlags.NONE, None) not in (Gio.FileType.DIRECTORY, Gio.FileType.UNKNOWN):
                self.open_window([file.get_parent()], [file.get_basename()])
            else:
                self.open_window([file])

    def open_window(self, folders=None, select=None):
        window = Window(self, folders, select)
        window.present()
        return window

    def set_cut(self, uris):
        self.cut = uris
        for window in self.get_windows():
            if isinstance(window, Window):
                for view in window.views():
                    view.restyle()


def main():
    GLib.set_prgname(APP_ID)
    GLib.set_application_name("FinderBreck")
    return App().run(sys.argv)
