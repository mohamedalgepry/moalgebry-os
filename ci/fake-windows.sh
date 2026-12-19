#!/bin/bash
# Test-only. Builds a disk that os-prober recognises as a Windows installation, so
# the boot menu's "another operating system is installed" path can be looked at in
# a real boot instead of being argued about. Nothing here ships in the image.
set -euo pipefail
image=${1:?usage: fake-windows.sh <image path>}
rm -f "$image"
truncate -s 2G "$image"
parted -s "$image" mklabel msdos mkpart primary ntfs 1MiB 100% set 1 boot on

loop=$(sudo losetup --find --show --partscan "$image")
cleanup() {
    sudo umount -q "${loop}p1" 2>/dev/null || true
    sudo losetup -d "$loop" 2>/dev/null || true
}
trap cleanup EXIT

sudo mkfs.ntfs -F -Q "${loop}p1"
sudo mkdir -p /mnt/moalgebry-fake-windows
sudo mount "${loop}p1" /mnt/moalgebry-fake-windows
sudo mkdir -p /mnt/moalgebry-fake-windows/Windows/System32 \
              /mnt/moalgebry-fake-windows/Windows/Boot \
              /mnt/moalgebry-fake-windows/Users
printf 'fake windows boot manager\n' | sudo tee /mnt/moalgebry-fake-windows/bootmgr >/dev/null
printf 'fake kernel\n' | sudo tee /mnt/moalgebry-fake-windows/Windows/System32/ntoskrnl.exe >/dev/null
printf 'fake boot config\n' | sudo tee /mnt/moalgebry-fake-windows/Windows/Boot/BCD >/dev/null
sudo umount /mnt/moalgebry-fake-windows
echo "fake Windows disk written: $image"
