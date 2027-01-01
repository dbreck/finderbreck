# FinderBreck for Linux

A separate app from the Mac version: GTK 4 and libadwaita in Python, made for Oracle Linux 10 with GNOME. One RPM covers Intel and ARM, and everything it needs is in Oracle's standard repositories.

## Install

```sh
sudo dnf install https://finderbreck.app/linux.rpm
```

Remove it with `sudo dnf remove finderbreck`. Settings are in `~/.config/finderbreck/settings.json`; bookmarks are shared with GNOME Files.

## Run from source, test, build

```sh
cd linux
python3 -m finderbreck
python3 -m unittest discover -s tests     # needs a desktop session, or put dbus-run-session -- in front
sh packaging/build.sh                     # makes dist/finderbreck-<version>-1.el10.noarch.rpm
```

The version is in `finderbreck/__init__.py`. Add the release to `data/*.metainfo.xml` and the changelog in `packaging/finderbreck.spec` too.

## How it fits together

- `core/`: no interface. `ops.py` runs copy, move, trash, restore, rename and undo on a worker thread; `archive`, `search`, `rename`, `paths` and `servers` are what they say.
- `window.py` holds every action and shortcut (`COMMANDS`), `folderview.py` the list and icon views, `pane.py` tabs and the path bar, `dialogs.py` the questions and panels.
- Servers go through GVfs, the same service GNOME Files uses. GNOME asks for the password and can keep it; the app never stores one.

## Worth knowing

- **Shortcuts must not reach the window behind an open dialog.** `Window._busy` stops them; keep new actions going through it.
- **Questions that delete start on Cancel**, so a stray Enter is harmless.
- **Servers have no Trash:** deleting there asks first, and a copy to a server can't be undone.
- **Server listings leave out details** such as size and hidden state. Check `has_attribute` before reading one.
- **Open a `PopoverMenu` when idle.** GTK adds the dividers late, and a menu opened sooner cuts off its last items.
- **File keys live on the file view**, not on the application, or text fields lose Delete, Ctrl+C and Space.
- **Video conversion needs RPM Fusion's ffmpeg.** Oracle Linux has none, and EPEL's `ffmpeg-free` can't read or make H.264. `video.INSTALL` holds the two commands the app shows; recheck them in a clean container when Oracle Linux moves to a new version. The RPM build has no ffmpeg, so its conversion tests are skipped: run them, and a conversion in the app itself, separately.
- **Releases:** the Mac updater and website read GitHub's `releases/latest`. Tag Linux versions `linux-v…` and mark them as prereleases, or Mac updates break. Then point `/linux.rpm` in `web/vercel.json` at the new file, update the version, date and release notes link in the Linux section of `web/index.html`, and deploy the site. None of that updates by itself.

## Testing in a real desktop

`tests/desktop/` drives the app with real keys and clicks inside a headless GNOME Shell and checks the files on disk. It needs an Oracle Linux 10 container running systemd (`--privileged`), a user `dan` (uid 1000) with lingering on, `gnome-shell`, `gnome-keyring`, `nautilus`, `xdg-user-dirs`, `samba` and `zip`, the scripts copied to `/lx`, and this repo at `/src`. For the server checks: hostname `danlinux` in `/etc/hosts`, a guest share `public` at `/srv/public` and a login share `My Files` at `/srv/files`. **`seed.sh` empties the home folder it runs in. Never run it outside a throwaway container.**

GNOME Shell crashes under Intel emulation on an Apple Silicon Mac, so `intel.sh` uses Mutter alone.

## Not in the Linux version

Column view, folder compare and sync, duplicates, tags, Git, image conversion, text editing, and automatic updates.
