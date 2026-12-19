#!/bin/bash
# Test-only. Builds a disk that looks like a Windows installation, so the boot
# menu's "another operating system is installed" path can be looked at in a real
# boot instead of being argued about. Nothing here ships in the image.
#
# Two partitions, because a UEFI Windows install has two: a FAT EFI system
# partition holding the Windows boot manager, and an NTFS system partition. The
# ESP is the one os-prober reads without needing an NTFS driver.
set -euo pipefail
image=${1:?usage: fake-windows.sh <image path>}
rm -f "$image"
truncate -s 2G "$image"
parted -s "$image" mklabel gpt \
    mkpart ESP fat32 1MiB 201MiB \
    mkpart Windows ntfs 201MiB 100% \
    set 1 esp on \
    set 1 boot on

loop=$(sudo losetup --find --show --partscan "$image")
cleanup() {
    sudo umount -q "${loop}p1" 2>/dev/null || true
    sudo umount -q "${loop}p2" 2>/dev/null || true
    sudo losetup -d "$loop" 2>/dev/null || true
}
trap cleanup EXIT

sudo mkfs.vfat -F 32 -n SYSTEM "${loop}p1"
sudo mkfs.ntfs -F -Q -L Windows "${loop}p2"

sudo mkdir -p /mnt/moalgebry-fake-esp /mnt/moalgebry-fake-windows
sudo mount "${loop}p1" /mnt/moalgebry-fake-esp
sudo mkdir -p /mnt/moalgebry-fake-esp/EFI/Microsoft/Boot /mnt/moalgebry-fake-esp/EFI/Boot
printf 'fake windows boot manager\n' | sudo tee /mnt/moalgebry-fake-esp/EFI/Microsoft/Boot/bootmgfw.efi >/dev/null
printf 'fake fallback loader\n' | sudo tee /mnt/moalgebry-fake-esp/EFI/Boot/bootx64.efi >/dev/null
printf 'fake boot config\n' | sudo tee /mnt/moalgebry-fake-esp/EFI/Microsoft/Boot/BCD >/dev/null
sudo umount /mnt/moalgebry-fake-esp

sudo mount "${loop}p2" /mnt/moalgebry-fake-windows
sudo mkdir -p /mnt/moalgebry-fake-windows/Windows/System32 /mnt/moalgebry-fake-windows/Users
printf 'fake windows boot manager\n' | sudo tee /mnt/moalgebry-fake-windows/bootmgr >/dev/null
printf 'fake kernel\n' | sudo tee /mnt/moalgebry-fake-windows/Windows/System32/ntoskrnl.exe >/dev/null
sudo umount /mnt/moalgebry-fake-windows
echo "fake Windows disk written: $image"
