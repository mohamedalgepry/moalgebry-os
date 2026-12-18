#!/bin/sh
# Make the ESP's fallback path work under Secure Boot.
#
# EFI/BOOT/BOOTX64.EFI is what a machine boots when its own boot entry is gone
# or its NVRAM was cleared. Calamares' own fallback copies grubx64.efi there,
# which is fine without Secure Boot and useless with it: firmware only runs a
# signed shim. So the shim goes in as BOOTX64.EFI, with grub and MokManager
# beside it, and the same for arm64 names if this ever runs there.
set -u

if [ ! -d /sys/firmware/efi ]; then
    echo "BIOS machine: there is no EFI fallback path to write."
    exit 0
fi

target=""
for candidate in /tmp/calamares-root-*; do
    [ -d "$candidate" ] && target="$candidate" && break
done
if [ -z "$target" ]; then
    echo "no target root mounted: cannot write the fallback."
    exit 1
fi
esp="$target/boot/efi"
if [ ! -d "$esp" ]; then
    echo "no EFI system partition on the target: cannot write the fallback."
    exit 1
fi

secure=no
if command -v mokutil >/dev/null 2>&1 && mokutil --sb-state 2>/dev/null | grep -qi enabled; then
    secure=yes
fi
echo "secure boot: $secure"

case "$(uname -m)" in
    aarch64|arm64) shim=shimaa64.efi; grub=grubaa64.efi; mok=mmia64.efi; boot=BOOTAA64.EFI ;;
    *)             shim=shimx64.efi;  grub=grubx64.efi;  mok=mmx64.efi;  boot=BOOTX64.EFI ;;
esac

source_dir="$esp/EFI/ubuntu"
if [ ! -d "$source_dir" ]; then
    echo "no EFI/ubuntu on the target: the bootloader step did not write an EFI install."
    exit 1
fi
install -d "$esp/EFI/BOOT"
copied=""
for pair in "$shim:$boot" "$grub:$grub" "$mok:$mok"; do
    from=${pair%%:*}; to=${pair##*:}
    if [ -f "$source_dir/$from" ]; then
        cp "$source_dir/$from" "$esp/EFI/BOOT/$to"
        copied="$copied $to"
    fi
done
echo "fallback written:$copied"
if [ "$secure" = yes ] && [ ! -f "$esp/EFI/BOOT/$boot" ]; then
    echo "Secure Boot is on and the fallback has no signed loader: a machine without a boot entry will not start."
    exit 1
fi
if [ -f "$esp/EFI/BOOT/$boot" ]; then
    echo "fallback loader present: EFI/BOOT/$boot"
else
    echo "no fallback loader was written."
    exit 1
fi
