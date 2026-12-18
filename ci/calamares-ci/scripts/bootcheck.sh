#!/bin/sh
# The install is not finished until the target disk can start.
#
# A script rather than inline command text: Calamares substitutes variables in a
# shellprocess command and refuses to run one that names a variable it does not
# know, which once failed the whole install on a shell loop.
#
# Every branch here fails the install rather than printing a warning. An earlier
# version listed the EFI loader files and carried on when none of them existed,
# so it would have passed an install with no bootloader at all.
set -u

fail() { echo "$*"; exit 1; }

arch=$(uname -m)
case "$arch" in
    aarch64|arm64) shim=shimaa64.efi; grub=grubaa64.efi; boot=BOOTAA64.EFI ;;
    *)             shim=shimx64.efi;  grub=grubx64.efi;  boot=BOOTX64.EFI ;;
esac

if [ -d /sys/firmware/efi ]; then
    echo "firmware: EFI (this machine booted from an EFI firmware interface), arch $arch"
else
    echo "firmware: BIOS (no /sys/firmware/efi on this machine), arch $arch"
fi
echo "grub packages in the live system:"
dpkg-query -W -f='  ${Package} ${Version}\n' 'grub*' 'shim*' 2>/dev/null || true
echo "unpackfs source:"
if [ -e /run/initramfs/live/LiveOS/rootfs.squashfs ]; then
    echo "  /run/initramfs/live/LiveOS/rootfs.squashfs present"
else
    echo "  /run/initramfs/live/LiveOS/rootfs.squashfs MISSING"
fi

# The target's own disk, not "some disk on the machine". findmnt reports a btrfs
# subvolume as /dev/vda2[/@], which lsblk cannot resolve, so the suffix is
# stripped before asking for the parent disk.
target=""
for candidate in /tmp/calamares-root-*; do
    [ -d "$candidate" ] && target="$candidate" && break
done
[ -n "$target" ] || fail "The installed root is not mounted anywhere: the install did not finish."

source=$(findmnt -rno SOURCE --target "$target" 2>/dev/null | head -1)
source=${source%%[*}
disk=$(lsblk -no PKNAME "$source" 2>/dev/null | head -1)
echo "target root: $target on ${source:-unknown}, disk ${disk:-unknown}"

# A kernel with no initramfs is a disk that does not boot, and grub.cfg has to
# point at that initramfs rather than at the Live image's.
kernel=$(ls -1 "$target/lib/modules" 2>/dev/null | sort -V | tail -1)
[ -n "$kernel" ] || fail "No kernel under $target/lib/modules: the target has no kernel."
echo "kernel in the target: $kernel"
if [ -s "$target/boot/initrd.img-$kernel" ]; then
    echo "initrd in the target: /boot/initrd.img-$kernel ($(stat -c%s "$target/boot/initrd.img-$kernel") bytes)"
else
    fail "The target has no initrd at /boot/initrd.img-$kernel: it will not boot."
fi
if [ -s "$target/boot/grub/grub.cfg" ]; then
    echo "grub.cfg in the target: /boot/grub/grub.cfg"
else
    fail "The target has no /boot/grub/grub.cfg: the bootloader step did not write one."
fi
if grep -q "initrd.img-$kernel" "$target/boot/grub/grub.cfg"; then
    echo "grub.cfg points at initrd.img-$kernel"
else
    fail "grub.cfg does not point at initrd.img-$kernel: the menu entry and the initramfs disagree."
fi

if [ -d /sys/firmware/efi ]; then
    mountpoint -q "$target/boot/efi" 2>/dev/null \
        || fail "EFI machine but no EFI system partition on the target: it will not start."
    echo "EFI install: /boot/efi is mounted on the target."
    # grub-install writes into EFI/<bootloader-id>, and the id is ours, so the
    # directory is found by what it holds. EFI/BOOT is the fallback, not the entry.
    loader_dir=""
    for d in "$target"/boot/efi/EFI/*; do
        [ -d "$d" ] || continue
        [ "$(basename "$d")" = "BOOT" ] && continue
        for f in "$shim" "$grub"; do
            if [ -f "$d/$f" ]; then
                echo "  present: /boot/efi/EFI/$(basename "$d")/$f"
                [ -n "$loader_dir" ] || loader_dir="$d"
            fi
        done
    done
    [ -n "$loader_dir" ] || fail "The ESP has neither $shim nor $grub under any EFI directory: the target has no EFI bootloader."
    if [ -f "$loader_dir/grub.cfg" ]; then
        echo "  present: /boot/efi/EFI/$(basename "$loader_dir")/grub.cfg"
    else
        fail "The ESP loader directory EFI/$(basename "$loader_dir") has no grub.cfg: the firmware has nothing to hand over to."
    fi
    if [ -f "$target/boot/efi/EFI/BOOT/$boot" ]; then
        echo "  fallback loader present: /boot/efi/EFI/BOOT/$boot"
    else
        echo "  WARNING: no fallback loader at EFI/BOOT/$boot (a machine with no boot entry will not start)"
    fi
else
    code=$(dd if="/dev/$disk" bs=512 count=1 2>/dev/null | head -c 440 | tr -d '\000' | wc -c)
    echo "boot code in the first sector of /dev/$disk: $code bytes"
    [ "$code" -eq 0 ] && fail "The target disk has no boot code: the bootloader step did not run or did not write."
    for f in boot/grub/i386-pc/core.img boot/grub/grub.cfg; do
        [ -e "$target/$f" ] || fail "MISSING: /$f in the target."
        echo "  present: /$f"
    done
fi
echo "the target disk can start"
