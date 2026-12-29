"""A shell under the files."""
import os
import gi
from gi.repository import Gdk, Gio, GLib, Gtk, Pango
from .core.paths import shell_quote
gi.require_version("Vte", "3.91")
from gi.repository import Vte


class Terminal(Gtk.Box):
    def __init__(self, window):
        super().__init__(orientation=Gtk.Orientation.VERTICAL)
        self.window, self.running = window, False
        bar = Gtk.Box(spacing=6, css_classes=["bar"])
        bar.append(Gtk.Label(label="Terminal", css_classes=["heading"], hexpand=True, xalign=0))
        here = Gtk.Button(label="Go to This Folder", css_classes=["tool"], tooltip_text="Types cd with the open folder’s path")
        here.connect("clicked", lambda *_: self.follow())
        close = Gtk.Button(icon_name="window-close-symbolic", css_classes=["tool"], tooltip_text="Hide (F4)", action_name="win.terminal")
        bar.append(here)
        bar.append(close)
        self.append(bar)
        self.shell = Vte.Terminal(vexpand=True, scrollback_lines=10000, font_desc=Pango.FontDescription("Monospace 11"))
        self.shell.set_color_background(self._color("#141416"))
        self.shell.set_color_foreground(self._color("#e8e7ea"))
        self.shell.connect("child-exited", self._ended)
        keys = Gtk.EventControllerKey(propagation_phase=Gtk.PropagationPhase.CAPTURE)
        keys.connect("key-pressed", self._key)
        self.shell.add_controller(keys)
        self.append(Gtk.ScrolledWindow(child=self.shell, vexpand=True))

    @staticmethod
    def _color(text):
        color = Gdk.RGBA()
        color.parse(text)
        return color

    def _key(self, _controller, key, _code, state):
        both = Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SHIFT_MASK
        if state & both != both or key not in (Gdk.KEY_C, Gdk.KEY_V):
            return False
        self.shell.copy_clipboard_format(Vte.Format.TEXT) if key == Gdk.KEY_C else self.shell.paste_clipboard()
        return True

    def start(self):
        if not self.running:
            self.running = True
            shell = os.environ.get("SHELL") or Vte.get_user_shell() or "/bin/bash"
            self.shell.spawn_async(Vte.PtyFlags.DEFAULT, self.window.view.folder.get_path() or GLib.get_home_dir(), [shell], None, GLib.SpawnFlags.DEFAULT, None, None, -1, None, None)
        self.shell.grab_focus()

    def _ended(self, *_):
        self.running = False
        self.shell.reset(True, True)
        self.window.lookup_action("terminal").change_state(GLib.Variant("b", False))

    def follow(self):
        path = self.window.view.folder.get_path()
        if path:
            self.start()
            self.shell.feed_child((" cd -- " + shell_quote(path) + "\n").encode())
