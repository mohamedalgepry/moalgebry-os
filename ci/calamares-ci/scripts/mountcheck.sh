#!/bin/sh
# What the installer thinks it is writing to, printed before anything is written.
#
# The run that got this far mounted nothing: the mount module reported
# "2 partitions, 0 mountable" and unpackfs then copied the system into the live
# session's own overlay until it ran out of space, which surfaced only as
# "rsync failed with error code 11" thirteen minutes later. This prints the
# target's partition table and the mounts the installer made, so a failure of
# that kind says what it is instead of hiding behind rsync.
#
# A script, not inline command text: Calamares substitutes variables in the
# configured text and refuses to run a command that names one it does not know.
echo "=== target mounts ==="
grep -E 'calamares-root|/dev/vda' /proc/mounts || echo "  nothing mounted from the target disk"
echo "=== partition table on /dev/vda ==="
sfdisk -d /dev/vda 2>&1 || echo "  sfdisk could not read the table"
echo "=== partitions and filesystems ==="
lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINT /dev/vda 2>&1 || true
echo "=== target root directory ==="
ls -d /tmp/calamares-root-* 2>/dev/null || echo "  no target root directory"
du -sh /tmp/calamares-root-* 2>/dev/null || true
