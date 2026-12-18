#!/bin/bash
set -e
set -o pipefail
set -u

# The live session used to come from the vendor's session package. On a plain
# Ubuntu base it is ours: one live user, no password, automatic login, and the
# usual live-session grants.
print_ok "Creating the live user..."
if ! id live >/dev/null 2>&1; then
    useradd --create-home --shell /bin/bash --uid 1000 --user-group live
fi
passwd -d live >/dev/null
for group in sudo adm cdrom dip plugdev lpadmin audio video render input; do
    getent group "$group" >/dev/null && usermod -aG "$group" live
done
judge "Create the live user"

print_ok "Granting the live user passwordless sudo..."
# The minimal desktop does not always pull sudo in, and the drop-in directory
# only exists once it is installed.
if ! command -v sudo >/dev/null 2>&1; then
    # The cleanup mod wipes the apt lists, so refresh them before installing.
    apt update
    apt install -y sudo
fi
install -d -m 0750 /etc/sudoers.d
echo 'live ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/90-live
chmod 0440 /etc/sudoers.d/90-live
judge "Grant passwordless sudo"

print_ok "Enabling automatic login for the live session..."
mkdir -p /etc/gdm3
cat > /etc/gdm3/custom.conf <<'EOF'
[daemon]
AutomaticLoginEnable=true
AutomaticLogin=live
TimedLoginEnable=false
EOF
judge "Enable automatic login"

# Test-only: an image that stops at the greeter, so the login screen can be
# photographed. Autologin is off, nothing else changes.
if grep -qs '^MOALGEBRY_CI_GREETER=1$' /root/moalgebry-ci.env; then
    print_ok "Test-only: disabling automatic login so the greeter stays up..."
    cat > /etc/gdm3/custom.conf <<'EOF'
[daemon]
AutomaticLoginEnable=false
TimedLoginEnable=false
EOF
    judge "Disable automatic login for the greeter test"
fi

print_ok "Setting the live hostname..."
echo moalgebry-live > /etc/hostname
judge "Set the live hostname"

# The live image must not carry first-boot state that a real installed system
# would have; the installer writes those files on the target.
# The media is mounted at /run/initramfs/live by dracut, but the ISO's own paths
# say /LiveOS and tools that were written against the media layout look there.
# One symlink makes both true, so a path that works on the ISO works in the
# running system.
if [ -d /run/initramfs/live/LiveOS ]; then
    ln -sfn /run/initramfs/live/LiveOS /LiveOS
fi

rm -f /etc/machine-id
touch /etc/machine-id
rm -rf /var/lib/ubuntu-advantage /var/lib/cloud
judge "Reset first-boot state"

# The first-run welcome is Ubuntu's, and on a hand-made live user it appears
# every boot. Mark setup as done for the live user and drop the autostart entry.
print_ok "Suppressing the first-run welcome in the live session..."
install -d -m 0700 -o live -g live /home/live/.config
: > /home/live/.config/gnome-initial-setup-done
chown live:live /home/live/.config/gnome-initial-setup-done
rm -f /etc/xdg/autostart/gnome-initial-setup-first-login.desktop
# Suppressing initial-setup is not enough: the tour is a second first-run window,
# and it is the one that appears with a raccoon and "Welcome to <distro>" after
# the session has been up for a while. Hiding it is the supported way to stop an
# autostart entry without removing the package.
for entry in org.gnome.Tour gnome-tour gnome-initial-setup-first-login; do
    cat > "/etc/xdg/autostart/$entry.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Hidden
Hidden=true
EOF
done
# The autostart override was not enough: the frame still shows Ubuntu's initial
# setup on the live desktop, drawing the base image's mascot under our distro name.
# On GNOME 50 it is started by a systemd user unit as well, so both routes are
# closed, and the done-flag goes into /etc/skel so every account made later has it.
for unit in gnome-initial-setup-first-login.service gnome-initial-setup-first-login.path; do
    systemctl --global mask "$unit" 2>/dev/null || true
done
install -d -m 0755 /etc/skel/.config
: > /etc/skel/.config/gnome-initial-setup-done
chown -R root:root /etc/skel/.config
# And the program itself, because it still ran: the last live session had
# /usr/libexec/gnome-initial-setup --upgrade-user in the process list and its
# launcher in the dock, carrying the Ubuntu logo. Diverting the binary is the
# packaged way to keep a program from running without deleting a file the package
# owns, and it survives an upgrade of that package.
# Both paths, because diverting one was not enough: a live desktop frame still
# showed the setup window's "Later / Finish setup" page behind the installer, and
# it takes the keyboard when it appears.
for program in /usr/libexec/gnome-initial-setup /usr/bin/gnome-initial-setup; do
    if [[ -x "$program" ]]; then
        dpkg-divert --package moalgebry --rename --add "$program" >/dev/null
        print_ok "diverted $program"
    fi
done
judge "Disable the first-run setup program"

# And prove it, so the build log carries the evidence rather than a later frame:
# no runnable setup program and no autostart entry that would launch one.
for program in /usr/libexec/gnome-initial-setup /usr/bin/gnome-initial-setup; do
    if [[ -x "$program" ]]; then
        print_error "$program is still executable: the live session will open its setup window"
        exit 1
    fi
done
for entry in /etc/xdg/autostart/*initial-setup* /usr/share/gnome/autostart/*initial-setup*; do
    if [[ -f "$entry" ]] && ! grep -q '^Hidden=true' "$entry"; then
        print_error "$entry still starts the first-run setup"
        exit 1
    fi
done
print_ok "no first-run setup program or autostart entry is left"
judge "Verify the first-run setup is gone"
judge "Suppress the first-run welcome and the tour"
