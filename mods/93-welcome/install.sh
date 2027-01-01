#!/bin/bash
set -e
set -o pipefail
set -u

# The welcome window: the first things a person needs, with no terminal in the
# way. It is our own GTK4/libadwaita application, reachable again later from the
# applications menu, and every action it offers goes through a backend that
# exists for the purpose: dconf for the desktop's own settings, systemd and apt
# through one polkit-protected helper for anything that needs root.
print_ok "Installing what the welcome window needs..."
# The cleanup mod wipes the apt lists, so refresh them before installing.
apt update
apt install -y python3-gi python3-gi-cairo gir1.2-gtk-4.0 gir1.2-adw-1 \
    pkexec flatpak network-manager zram-tools
judge "Install the welcome window's dependencies"

# Keep the installed default at half RAM. Only Welcome exposes the switch;
# Calamares neither asks about zram nor installs it conditionally.
printf 'ALGO=zstd\nPERCENT=50\nPRIORITY=100\n' > /etc/default/zramswap
systemctl enable zramswap.service
judge "Enable the default half-RAM zram configuration"

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

print_ok "Installing the welcome window..."
install -d -m 0755 /usr/libexec /usr/share/moalgebry
# The live session's first window: try Moalgebry, or install it. It runs only in
# the live session and never in a CI build (both checked inside the program), so a
# shipped image asks the question and a test run is not blocked by a window.
install -m 0755 "$here/files/moalgebry-live-welcome" /usr/local/bin/moalgebry-live-welcome
install -d -m 0755 /etc/xdg/autostart
install -m 0644 "$here/files/moalgebry-live-welcome.desktop" \
    /etc/xdg/autostart/moalgebry-live-welcome.desktop
install -m 0755 "$here/files/moalgebry-welcome" /usr/libexec/moalgebry-welcome
# A launcher in PATH too, because the menu entry and the autostart both use it.
install -d -m 0755 /usr/local/bin
ln -sf /usr/libexec/moalgebry-welcome /usr/local/bin/moalgebry-welcome
install -m 0755 "$here/files/moalgebry-welcome-helper" /usr/libexec/moalgebry-welcome-helper
# One camera check, read by the window and by the privileged helper, so the row
# cannot offer something the helper would refuse.
install -d -m 0755 /usr/local/lib/moalgebry
install -m 0644 "$here/files/ir_camera.py" /usr/local/lib/moalgebry/ir_camera.py
install -m 0755 "$here/files/moalgebry-ir-camera" /usr/local/bin/moalgebry-ir-camera
install -d -m 0755 /usr/share/polkit-1/actions
install -m 0644 "$here/files/org.moalgebry.welcome.policy" \
    /usr/share/polkit-1/actions/org.moalgebry.welcome.policy
judge "Install the welcome window"

print_ok "Adding it to the menu and to the first login..."
install -d -m 0755 /usr/share/applications /etc/xdg/autostart
# The file name has to be the application id, exactly, or the shell cannot match
# the running window to this entry: the window then has no icon in the taskbar and
# a generic one in the overview, while the app list entry looks right. That is the
# kind of "the icon is not in place" that a package listing cannot show you.
cat > /usr/share/applications/org.moalgebry.Welcome.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=Welcome to Moalgebry
Comment=Set up language, network, updates, software and appearance
Exec=/usr/local/bin/moalgebry-welcome
Icon=moalgebry
Terminal=false
StartupWMClass=org.moalgebry.Welcome
Categories=System;Settings;
Keywords=welcome;setup;first;run;
EOF
# The application itself exits at once when the first run is already done, so the
# autostart entry is harmless after the first login and the menu entry always
# works.
# A CI run can then ask the running program for its Python stacks when the first
# login shows no window. The variable is set only in a CI build; a shipped image
# gets the plain command and no such handler in the program.
welcome_exec="/usr/local/bin/moalgebry-welcome --autostart"
if [ "${MOALGEBRY_CI_INSTALL:-0}" = 1 ]; then
    welcome_exec="/usr/bin/env MOALGEBRY_WELCOME_DUMP=1 ${welcome_exec}"
fi
cat > /etc/xdg/autostart/moalgebry-welcome.desktop <<EOF
[Desktop Entry]
Type=Application
Name=Moalgebry welcome
Exec=${welcome_exec}
X-GNOME-Autostart-enabled=true
NoDisplay=true
EOF
judge "Add the welcome window to the menu and the first login"
