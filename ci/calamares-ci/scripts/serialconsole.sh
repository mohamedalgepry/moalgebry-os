#!/bin/sh
# Give the installed system a console the test machine can read.
#
# A kernel command line with no console= prints nothing to the serial port, so a
# booted disk produced an empty log and the only evidence of what happened on the
# other side was a picture. This adds the serial console to the target's own
# /etc/default/grub and prints the line it wrote, so the build log carries the
# proof instead of an intention. The bootloader step runs after this one and
# regenerates grub.cfg from the file this writes.
set -u

target=""
for candidate in /tmp/calamares-root-*; do
    [ -d "$candidate" ] && target="$candidate" && break
done
[ -n "$target" ] || { echo "no target root mounted: cannot set the console."; exit 1; }

defaults="$target/etc/default/grub"
if [ ! -f "$defaults" ]; then
    echo "no /etc/default/grub in the target: the bootloader step would have nothing to read."
    exit 1
fi

if grep -q '^GRUB_CMDLINE_LINUX_DEFAULT=' "$defaults"; then
    sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT="\(.*\)"$/GRUB_CMDLINE_LINUX_DEFAULT="\1 console=ttyS0,115200"/' "$defaults"
else
    echo 'GRUB_CMDLINE_LINUX_DEFAULT="console=ttyS0,115200"' >> "$defaults"
fi

line=$(grep '^GRUB_CMDLINE_LINUX_DEFAULT=' "$defaults")
case "$line" in
    *console=ttyS0*) echo "target cmdline: $line" ;;
    *) echo "the target cmdline has no serial console: $line"; exit 1 ;;
esac
