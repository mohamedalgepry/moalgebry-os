#!/bin/bash

set -e                  # exit on error
set -o pipefail         # exit on pipeline error
set -u                  # treat unset variable as error

wait_network

# Plain Ubuntu base. Everything here comes from the Ubuntu archive; no vendor
# package and no vendor apt source is involved. The kernel is Ubuntu's own HWE
# kernel, which is the one that carries the driver support this image is for.
print_ok "Installing the Ubuntu HWE kernel and the minimal desktop..."
apt install -y \
    linux-generic-hwe-26.04 \
    ubuntu-desktop-minimal \
    dracut \
    dracut-core \
    dracut-install \
    laptop-detect \
    os-prober \
    keyutils \
    --install-recommends
judge "Install the Ubuntu kernel and the minimal desktop"

# Both bootloaders, named explicitly rather than left to a Recommends edge.
#
# The image carried grub-pc only, so on a UEFI machine the installer had no EFI
# bootloader to write into the ESP and no efibootmgr to make an entry with. That
# is invisible on the BIOS test machine and fatal on almost every machine made
# since 2015, which is why it is a package list and not a note.
print_ok "Installing both bootloaders: BIOS and EFI, signed for Secure Boot..."
apt install -y --install-recommends \
    grub-pc \
    grub-pc-bin \
    grub-efi-amd64-bin \
    grub-efi-amd64-signed \
    shim-signed \
    efibootmgr
for tool in grub-install grub-mkconfig efibootmgr; do
    command -v "$tool" >/dev/null || {
        print_error "$tool is missing: the installer cannot make a bootable disk without it"
        exit 1
    }
done
judge "Install both bootloaders"

# What the vendor layer used to hand us for free, spelled out here so it is
# ours: Arabic as a first-class language, input methods, driver tooling, the
# session, and a plymouth splash we control.
print_ok "Installing Arabic, input methods, driver tooling and session defaults..."
apt install -y \
    language-pack-ar \
    language-pack-gnome-ar \
    fonts-noto-core \
    fonts-noto-extra \
    fonts-noto-ui-core \
    ibus \
    ibus-gtk3 \
    ibus-gtk4 \
    ubuntu-drivers-common \
    fwupd \
    network-manager \
    plymouth \
    plymouth-themes \
    ubuntu-session \
    gdm3 \
    sudo \
    curl \
    gnupg \
    gnome-text-editor \
    gnome-calendar \
    gnome-software \
    nautilus \
    --install-recommends
judge "Install Arabic, input methods, driver tooling and session defaults"

# One terminal, not two. Ubuntu 26.04's desktop depends on xdg-terminal-exec, whose
# Ubuntu list names org.gnome.Ptyxis.desktop, so Ctrl+Alt+T opens Ptyxis whatever else
# is installed. gnome-terminal was named here and put a second entry called "Terminal"
# in the application grid - two identical names, one of them redundant. It is removed
# unless something else in the image depends on it, and the removal is simulated first
# so a metapackage is never taken down with it.
if dpkg -s gnome-terminal >/dev/null 2>&1; then
    if apt-get -s remove gnome-terminal 2>/dev/null | grep -q '^Remv ubuntu-desktop'; then
        print_warn "gnome-terminal stays: removing it would take a desktop metapackage with it"
    else
        apt-get remove -y --purge gnome-terminal
        judge "Remove the second terminal"
    fi
fi

# Two programs that are for a different audience or a different desktop. Discover is
# KDE's store and this image has GNOME Software for the same job, so it is not
# installed at all above; Sysprof is a profiler for people writing programs. Both are
# removed only if nothing needs them: the removal is simulated first, and a package a
# metapackage depends on is left alone and said so.
for extra in discover sysprof; do
    if dpkg -s "$extra" >/dev/null 2>&1; then
        if apt-get -s remove "$extra" 2>/dev/null | grep -q '^Remv ubuntu-desktop'; then
            print_warn "$extra stays: removing it would take a desktop metapackage with it"
        else
            apt-get remove -y --purge "$extra"
            judge "Remove $extra"
        fi
    fi
done

# He wants the snap store and Flatpak both present, so both are kept and wired
# here rather than left to whatever the desktop seed happens to pull in.
print_ok "Installing the snap store and Flatpak..."
apt install -y \
    snapd \
    flatpak \
    gnome-software-plugin-flatpak \
    --install-recommends
judge "Install the snap store and Flatpak"

# Deliberately not installed: LibreOffice and Thunderbird (size), and every
# vendor package, which this base has none of by construction.

# The Welcome mod owns the default zram settings and the user's switch.
