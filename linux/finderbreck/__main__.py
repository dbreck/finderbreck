import sys
import gi
for name, version in (("Gtk", "4.0"), ("Gdk", "4.0"), ("Adw", "1")):
    gi.require_version(name, version)
from .app import main  # noqa: E402

sys.exit(main())
