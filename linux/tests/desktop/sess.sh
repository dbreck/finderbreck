#!/bin/bash
# Real GNOME Shell, headless. Runs "$@" inside the session.
export XDG_RUNTIME_DIR=/run/user/1000 LANG=en_US.UTF-8 XDG_CURRENT_DESKTOP=GNOME XDG_SESSION_TYPE=wayland LIBGL_ALWAYS_SOFTWARE=1 NO_AT_BRIDGE=1 XDG_DATA_DIRS=/usr/local/share:/usr/share
rm -f $XDG_RUNTIME_DIR/wayland-* $XDG_RUNTIME_DIR/wl-t*
export DBUS_SESSION_BUS_ADDRESS=unix:path=$XDG_RUNTIME_DIR/bus
exec bash -c '
gsettings set org.gnome.desktop.interface color-scheme prefer-dark; gsettings set org.gnome.shell welcome-dialog-last-shown-version 99; gsettings set org.gnome.desktop.screensaver lock-enabled false; gsettings set org.gnome.desktop.session idle-delay 0
printf "" | gnome-keyring-daemon --unlock --components=secrets >/dev/null 2>&1
gnome-shell --headless --wayland --no-x11 --unsafe-mode --virtual-monitor 1600x1000 --wayland-display wl-t >/tmp/shell.log 2>&1 & M=$!
for i in $(seq 60); do gdbus call --session -d org.gnome.Shell -o /org/gnome/Shell -m org.gnome.Shell.Eval "1" >/dev/null 2>&1 && break; sleep .3; done; sleep 1
gdbus call --session -d org.gnome.Shell -o /org/gnome/Shell -m org.gnome.Shell.Eval "Main.overview.hide()" >/dev/null 2>&1
WAYLAND_DISPLAY=wl-t "$@"; r=$?; kill $M; exit $r' sh "$@"
