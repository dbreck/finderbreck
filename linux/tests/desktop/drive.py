"""Real input and screenshots for a headless GNOME session."""
import time
from gi.repository import Gio, GLib
bus = Gio.bus_get_sync(Gio.BusType.SESSION)
def call(d, p, i, m, a=None): return bus.call_sync(d, p, i, m, a, None, 0, 15000, None)
RD = "org.gnome.Mutter.RemoteDesktop"; SC = "org.gnome.Mutter.ScreenCast"
class Drive:
    def __init__(s):
        s.p = call(RD, "/org/gnome/Mutter/RemoteDesktop", RD, "CreateSession").unpack()[0]
        sid = call(RD, s.p, "org.freedesktop.DBus.Properties", "Get", GLib.Variant("(ss)", (RD + ".Session", "SessionId"))).unpack()[0]
        sc = call(SC, "/org/gnome/Mutter/ScreenCast", SC, "CreateSession", GLib.Variant("(a{sv})", ({"remote-desktop-session-id": GLib.Variant("s", sid)},))).unpack()[0]
        s.stream = call(SC, sc, SC + ".Session", "RecordMonitor", GLib.Variant("(sa{sv})", ("Meta-0", {}))).unpack()[0]
        s.do("Start")
    def do(s, m, v=None): call(RD, s.p, RD + ".Session", m, v); time.sleep(.03)
    def move(s, x, y): s.do("NotifyPointerMotionAbsolute", GLib.Variant("(sdd)", (s.stream, float(x), float(y))))
    def button(s, down, b=0x110): s.do("NotifyPointerButton", GLib.Variant("(ib)", (b, down)))
    def click(s, x, y, b=0x110, n=1):
        s.move(x, y); time.sleep(.08)
        for _ in range(n): s.button(True, b); s.button(False, b)
        time.sleep(.35)
    def drag(s, x1, y1, x2, y2):
        s.move(x1, y1); time.sleep(.1); s.button(True); time.sleep(.1)
        for i in range(1, 21): s.move(x1 + (x2 - x1) * i / 20, y1 + (y2 - y1) * i / 20)
        time.sleep(.4); s.button(False); time.sleep(.6)
    MODS = {"ctrl": 0xffe3, "shift": 0xffe1, "alt": 0xffe9}
    def key(s, combo):
        from gi.repository import Gdk
        *mods, k = combo.split("+") if combo != "+" else ["+"]
        sym = lambda v, d: s.do("NotifyKeyboardKeysym", GLib.Variant("(ub)", (v, d)))
        for m in mods: sym(s.MODS[m], True)
        v = Gdk.keyval_from_name(k); sym(v, True); sym(v, False)
        for m in reversed(mods): sym(s.MODS[m], False)
        time.sleep(.3)
    def type(s, text):
        from gi.repository import Gdk
        for c in text:
            v = Gdk.unicode_to_keyval(ord(c))
            s.do("NotifyKeyboardKeysym", GLib.Variant("(ub)", (v, True))); s.do("NotifyKeyboardKeysym", GLib.Variant("(ub)", (v, False)))
        time.sleep(.3)
def shot(path): time.sleep(.3); return call("org.gnome.Shell", "/org/gnome/Shell/Screenshot", "org.gnome.Shell.Screenshot", "Screenshot", GLib.Variant("(bbs)", (False, False, path))).unpack()
