export XDG_RUNTIME_DIR=/run/user/1000 LANG=C.UTF-8 LIBGL_ALWAYS_SOFTWARE=1 XDG_CURRENT_DESKTOP=GNOME DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus
rm -f /tmp/app.log; pkill mutter; pkill pipewire; pkill python3; bash /lx/seed.sh 2>/dev/null; rm -f $XDG_RUNTIME_DIR/wayland-* $XDG_RUNTIME_DIR/wl-t*
(pipewire >/tmp/pw.log 2>&1 &); sleep 2; (wireplumber >/tmp/wp.log 2>&1 &); sleep 1
(mutter --headless --wayland --no-x11 --virtual-monitor 1600x1000 --wayland-display wl-t >/tmp/mutter.log 2>&1 &); sleep 8
WAYLAND_DISPLAY=wl-t timeout 200 python3 /lx/x86.py 2>&1 | tail -20; echo "-- app"; grep -v "^$" /tmp/app.log | grep -v MESA | tail -12 | cut -c1-300; echo "-- pw"; tail -3 /tmp/pw.log; pkill mutter; pkill pipewire
