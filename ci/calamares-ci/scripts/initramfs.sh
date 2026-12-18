#!/bin/sh
# Build the installed system's initramfs with the generator this image uses.
#
# Calamares' own initramfs module calls update-initramfs, which belongs to
# initramfs-tools; this image is dracut-based. This script runs in the live
# system, finds the target root and runs the generator inside it, so /boot and
# /lib/modules are the installed system's own. It fails if no initrd is written.
set -u

fail() { echo "$*"; exit 1; }

target=""
for candidate in /tmp/calamares-root-*; do
    [ -d "$candidate" ] && target="$candidate" && break
done
[ -n "$target" ] || fail "no target root mounted: there is nothing to build an initramfs for."
echo "target root: $target"

kernel=$(ls -1 "$target/lib/modules" 2>/dev/null | sort -V | tail -1)
[ -n "$kernel" ] || fail "no kernel under $target/lib/modules: the target has no kernel."
echo "kernel: $kernel"

if [ -x "$target/usr/bin/dracut" ] || [ -x "$target/sbin/dracut" ] || [ -x "$target/usr/sbin/dracut" ]; then
    echo "generator: dracut"
    chroot "$target" /bin/sh -c "dracut --force --kver '$kernel' '/boot/initrd.img-$kernel'" \
        || fail "dracut failed inside the target."
elif [ -x "$target/usr/sbin/update-initramfs" ] || [ -x "$target/sbin/update-initramfs" ]; then
    echo "generator: update-initramfs"
    chroot "$target" /bin/sh -c "update-initramfs -u -k '$kernel'" \
        || fail "update-initramfs failed inside the target."
else
    fail "neither dracut nor update-initramfs is in the target: the installed system cannot boot."
fi

if [ -s "$target/boot/initrd.img-$kernel" ]; then
    echo "initrd written: /boot/initrd.img-$kernel ($(stat -c%s "$target/boot/initrd.img-$kernel") bytes)"
else
    fail "no initrd at /boot/initrd.img-$kernel after the generator ran."
fi
