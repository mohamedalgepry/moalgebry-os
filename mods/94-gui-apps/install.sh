#!/bin/bash
set -e
set -o pipefail
set -u

# The applications that close the gaps in docs/settings-audit.md. Each one is an
# application that already exists for the job; none of this is a settings screen
# we wrote ourselves.
print_ok "Installing the desktop applications..."
# The cleanup mod wipes the apt lists, so refresh them before installing.
apt update
apt install -y \
    gnome-software \
    gnome-software-plugin-snap \
    gnome-software-plugin-flatpak \
    gdebi \
    software-properties-gtk \
    gnome-disk-utility \
    deja-dup \
    gufw \
    libfuse2
judge "Install the desktop applications"

# AppImages need libfuse2 to mount their own filesystem, and the settings window
# installs them. The image's package lists are wiped by the cleanup mod, so the
# install step's own `apt-get install libfuse2` could not find the package on a
# freshly installed machine without reaching the archive first; carrying it here
# means the first AppImage a person installs works offline as well.
if dpkg -s libfuse2 >/dev/null 2>&1; then
    print_ok "libfuse2 is installed for AppImages."
else
    print_error "libfuse2 is missing: installed AppImages would not run"
    exit 1
fi

# One store for snap, flatpak and the archive: GNOME Software with both plugins
# and the apt backend through PackageKit. The archive's own packages come from
# PackageKit, so the three sources appear in one window rather than three.
print_ok "Making sure the store has the sources it needs..."
if command -v flatpak >/dev/null 2>&1; then
    flatpak remote-add --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo || true
fi
# The snap plugin needs snapd's socket; snapd is in the image already.
if systemctl list-unit-files snapd.socket >/dev/null 2>&1; then
    systemctl enable snapd.socket >/dev/null 2>&1 || true
fi
judge "Prepare the store's sources"

# gdebi registers itself for the .deb MIME type; say so if it did not, because a
# double-click that opens an archive manager instead is the exact gap this closes.
if command -v gdebi >/dev/null 2>&1; then
    print_ok "gdebi is installed for double-click .deb installs."
else
    print_warn "gdebi is missing: double-clicking a .deb will not install it."
fi
