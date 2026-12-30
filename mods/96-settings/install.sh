#!/bin/bash
set -e
set -o pipefail
set -u

# The settings app: one window for the things a person changes after the first
# day, and the shared program that sets the look.
#
# It installs from the archive, like every other Moalgebry package, so a fix
# reaches an installed machine through the same update path as the rest.

print_ok "Installing Moalgebry settings..."

# The look a person chooses is written down and drawn by the next session, and this is
# the step that draws it: a look applied to a session that is already running empties the
# bar of its applications (the taskbar keeps its place and the clock and start button
# still draw, but everything the shell paints from an icon theme stops being painted),
# while a look written before a session starts is drawn correctly. The window therefore
# changes nothing in the running session and this runs once at login, before the shell
# builds the bar.
print_ok "Installing the login step that applies a chosen look..."
install -d -m 0755 /usr/lib/systemd/user
cat > /usr/lib/systemd/user/moalgebry-pending-look.service <<'UNIT'
[Unit]
Description=Apply the look chosen before this login
# Before the session, not beside it. A look written into a session that is already
# running empties the bar of its applications: the panel is told its element positions
# while dash-to-panel is drawing, and the applications stop being painted (runs
# 52563471703, 52551863698). Ordered here, the shell starts with the values already on
# disk and never reloads anything - which is what the CI frames of 52600415434 show,
# where the keys were written before the session that was photographed.
Before=gnome-session-manager@gnome.service gnome-session@gnome.target
# A login must never fail because a look did not apply. The dash makes systemd ignore
# the exit status, and the program itself says in the journal what went wrong; a look
# that no longer exists is taken out of the pending file and reported once.
[Service]
Type=oneshot
ExecStart=-/usr/bin/moalgebry-settings --apply-pending
[Install]
WantedBy=default.target
UNIT
install -d -m 0755 /etc/systemd/user/default.target.wants
ln -sf /usr/lib/systemd/user/moalgebry-pending-look.service \
    /etc/systemd/user/default.target.wants/moalgebry-pending-look.service

packages=(/root/packages/moalgebry-settings_*_all.deb /root/packages/moalgebry-settings_*_amd64.deb)
shopt -s nullglob
found=()
for candidate in "${packages[@]}"; do
    [ -e "$candidate" ] && found+=("$candidate")
done
shopt -u nullglob

if [ ${#found[@]} -eq 0 ]; then
    print_error "No moalgebry-settings package in packages/"
    exit 1
fi

# The newest package, not the first one the shell happened to list: packages/ keeps
# the older builds, and the glob puts 0.1.0 first, so this installed a two-version-old
# program while the newer one sat beside it.
newest=$(printf '%s\n' "${found[@]}" | sort -V | tail -1)
print_ok "Installing $(basename "$newest")"
apt install -y --no-install-recommends "$newest"

for path in /usr/bin/moalgebry-settings /usr/bin/moalgebry-look; do
    if [ ! -x "$path" ]; then
        print_error "$path is missing after the install"
        exit 1
    fi
done

# The privileged half and the policy that lets only that path be started with
# pkexec.
install -Dm755 /root/mods/96-settings/files/moalgebry-settings-helper /usr/libexec/moalgebry-settings-helper
install -Dm644 /root/mods/96-settings/files/org.moalgebry.settings.policy \
    /usr/share/polkit-1/actions/org.moalgebry.settings.policy

if [ ! -x /usr/libexec/moalgebry-settings-helper ]; then
    print_error "the settings helper did not install"
    exit 1
fi

judge "Install Moalgebry settings"
