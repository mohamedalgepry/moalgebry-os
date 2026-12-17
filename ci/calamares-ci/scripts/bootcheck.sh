#!/bin/sh
# The install is not finished until the target disk can start.
#
# This lives in a script rather than in the shellprocess configuration because
# Calamares substitutes variables in the configured command text and refuses to
# run a command that uses a name it does not know: a loop over
# /tmp/calamares-root-* failed the whole install with
# 'Missing variables: QList("d","d","d","d")' before unpackfs had even started.
# A script is opaque to that pass, so the checks below run as written.
set -u

if [ -d /sys/firmware/efi ]; then
    echo "firmware: EFI (this machine booted from an EFI firmware interface)"
else
    echo "firmware: BIOS (no /sys/firmware/efi on this machine)"
fi
echo "grub packages in the live system:"
dpkg-query -W -f='  ${Package} ${Version}\n' 'grub*' 2>/dev/null || true
echo "unpackfs source and whether it is there:"
if [ -e /run/initramfs/live/LiveOS/rootfs.squashfs ]; then
    echo "  /run/initramfs/live/LiveOS/rootfs.squashfs present"
else
    echo "  /run/initramfs/live/LiveOS/rootfs.squashfs MISSING"
fi
if [ -e /LiveOS/rootfs.squashfs ]; then echo "  /LiveOS/rootfs.squashfs present"; fi
echo "update-initramfs: $(command -v update-initramfs || echo missing)"

# The target's own disk, not "some disk on the machine". The root of the install
# is mounted under /tmp/calamares-root-*, so its backing device and that device's
# disk are both findable, and the boot files are checked inside the target as
# well as in the sector.
target=""
for candidate in /tmp/calamares-root-*; do
    [ -d "$candidate" ] && target="$candidate" && break
done
if [ -z "$target" ]; then
    echo "The installed root is not mounted anywhere: the install did not finish."
    exit 1
fi
source=$(findmnt -rno SOURCE --target "$target" 2>/dev/null | head -1)
disk=$(lsblk -no PKNAME "$source" 2>/dev/null | head -1)
echo "target root: $target on ${source:-unknown}, disk ${disk:-unknown}"
if [ -d /sys/firmware/efi ]; then
    if mountpoint -q "$target/boot/efi" 2>/dev/null; then
        echo "EFI install: /boot/efi is mounted on the target."
    else
        echo "EFI machine but no EFI system partition on the target: it will not start."
        exit 1
    fi
    for f in EFI/ubuntu/shimx64.efi EFI/ubuntu/grubx64.efi EFI/BOOT/BOOTX64.EFI; do
        if [ -e "$target/boot/efi/$f" ]; then echo "  present: /boot/efi/$f"; fi
    done
else
    code=$(dd if="/dev/$disk" bs=512 count=1 2>/dev/null | head -c 440 | tr -d '\000' | wc -c)
    echo "boot code in the first sector of /dev/$disk: $code bytes"
    if [ "$code" -eq 0 ]; then
        echo "The target disk has no boot code: the bootloader step did not run or did not write."
        exit 1
    fi
    for f in boot/grub/i386-pc/core.img boot/grub/grub.cfg; do
        if [ -e "$target/$f" ]; then
            echo "  present: /$f"
        else
            echo "  MISSING: /$f"
            exit 1
        fi
    done
fi
echo "the target disk can start"
