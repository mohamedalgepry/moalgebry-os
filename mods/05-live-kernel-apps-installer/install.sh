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
    discover \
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
    zram-tools \
    gnome-terminal \
    gnome-text-editor \
    gnome-calendar \
    gnome-software \
    nautilus \
    --install-recommends
judge "Install Arabic, input methods, driver tooling and session defaults"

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

# zram is on by default at half of RAM, on the Live image as well as the
# installed system, so the machine feels responsive before anything is installed.
print_ok "Enabling zram at 50 percent of RAM..."
printf 'ALGO=zstd\nPERCENT=50\nPRIORITY=100\n' > /etc/default/zramswap
judge "Enable zram at 50 percent of RAM"
