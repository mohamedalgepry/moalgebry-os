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

# The value is read out and written back rather than pattern-replaced, because the
# first version only matched double quotes: the target's line is single-quoted
# ('quiet splash resume=UUID=...'), the substitution matched nothing, the check
# below failed the install, and a run that had installed cleanly up to job 29 died
# with "External command finished with errors". Both quote styles are handled now.
value=$(sed -n 's/^GRUB_CMDLINE_LINUX_DEFAULT=//p' "$defaults" | head -1)
value=$(printf '%s' "$value" | sed -e "s/^[\"']//" -e "s/[\"']$//")
sed -i '/^GRUB_CMDLINE_LINUX_DEFAULT=/d' "$defaults"
# plymouth.ignore-serial-consoles is part of the test, not of the product: with a
# serial console on the command line Plymouth draws on that terminal instead of the
# screen, so the graphical console stayed black through the whole boot and the test
# was photographing its own harness. The shipped image does not carry console=ttyS0,
# so it does not need this either.
printf 'GRUB_CMDLINE_LINUX_DEFAULT="%s console=ttyS0,115200 plymouth.ignore-serial-consoles"\n' "$value" >> "$defaults"

line=$(grep '^GRUB_CMDLINE_LINUX_DEFAULT=' "$defaults")
case "$line" in
    *console=ttyS0*) echo "target cmdline: $line" ;;
    *) echo "the target cmdline has no serial console: $line"; exit 1 ;;
esac
