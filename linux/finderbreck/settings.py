"""Preferences and window state, in ~/.config/finderbreck/settings.json."""
import json
import os
from gi.repository import GLib

DEFAULTS = {"accent": "Magenta", "scheme": "dark", "hidden": False, "view": "list", "icon_size": 72, "sort": "name", "descending": False, "dual": False,
            "inspector": True, "terminal": False, "width": 1240, "height": 780, "maximized": False, "sidebar_width": 210, "inspector_width": 270,
            "tabs": [], "servers": [], "recents": [], "welcomed": False, "restore": True,
            "toolbar_colors": {}, "toolbar_color_style": "icon"}


class Settings:
    def __init__(self):
        self.path = os.path.join(GLib.get_user_config_dir(), "finderbreck", "settings.json")
        self.watchers, self._pending, self.values = [], 0, dict(DEFAULTS)
        try:
            with open(self.path) as handle:
                saved = json.load(handle)
            self.values.update({k: v for k, v in saved.items() if k in DEFAULTS and type(v) is type(DEFAULTS[k])})
        except (OSError, ValueError, AttributeError):
            pass

    def __getitem__(self, key):
        return self.values[key]

    def __setitem__(self, key, value):
        if self.values[key] == value:
            return
        self.values[key] = value
        for watcher in list(self.watchers):
            watcher(key)
        if not self._pending:
            self._pending = GLib.timeout_add(400, self.save)

    def save(self):
        self._pending = 0
        try:
            os.makedirs(os.path.dirname(self.path), exist_ok=True)
            with open(self.path + ".new", "w") as handle:
                json.dump(self.values, handle, indent=1)
            os.replace(self.path + ".new", self.path)
        except OSError as error:
            print("Couldn’t save settings:", error)
        return GLib.SOURCE_REMOVE

    def remember(self, key, value, limit):
        self[key] = ([value] + [v for v in self[key] if v != value])[:limit]


settings = Settings()
