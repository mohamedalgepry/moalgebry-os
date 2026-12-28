#!/bin/bash

set -e
set -o pipefail
set -u

# xdg-desktop-portal and its GNOME backend deadlock against each other at login, and
# what a person feels is every GTK program taking most of a minute to open.
#
# The log of one live session, in order:
#   19:42:30  Starting xdg-desktop-portal.service            (the frontend)
#   19:42:35  Starting xdg-desktop-portal-gnome.service      (the backend)
#   19:43:19  a bare GTK+libadwaita import took 62.74 s: "Cannot get portal
#             org.freedesktop.portal.Settings version: timed out"
#   19:43:51  xdg-desktop-portal: "Failed to create settings proxy: Error calling
#             StartServiceByName for org.freedesktop.impl.portal.desktop.gnome:
#             Timeout was reached"
#   19:44:00  systemd: "xdg-desktop-portal.service: start operation timed out.
#             Terminating." and then "Failed with result 'timeout'"
#   19:44:02  the backend finally starts, two seconds after the frontend was killed
#
# The frontend waits for the backend to register while the backend - a GTK4 program -
# asks the frontend for portal.Settings before it registers: a cycle, and the frontend
# loses it. After that nothing answers org.freedesktop.portal.Desktop, so every GTK
# program on the machine waits out its own timeout before it draws anything. The
# installed system measures the same thing: a bare import at 46.23 s with the same
# warning.
#
# The backend is told not to consult the portal for its own GTK settings. That breaks
# the cycle and nothing else: the portal still serves every other program, and the
# backend still serves files, printing, screenshots and the rest.
drop_in_dir=/etc/systemd/user/xdg-desktop-portal-gnome.service.d
drop_in="$drop_in_dir/10-no-gtk-portal.conf"
install -d -m 0755 "$drop_in_dir"
cat > "$drop_in" <<'CONF'
[Service]
Environment=GTK_USE_PORTAL=0
CONF
chmod 0644 "$drop_in"
print_ok "told the GNOME portal backend not to ask the portal for its own GTK settings"
