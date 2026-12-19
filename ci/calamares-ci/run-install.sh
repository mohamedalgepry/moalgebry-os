#!/bin/bash
# Test-only: run the unattended install from inside the live session and report
# every step on the serial console, which is where the harness reads it.
set -u
set -x
exec >/dev/ttyS0 2>&1
# Give the harness time to photograph the live desktop and to read the session
# report before the installer takes the machine over.
sleep 60
echo "=== ci-install begin ==="
echo "user: $(id -un)"
echo "display: ${DISPLAY:-none} wayland: ${WAYLAND_DISPLAY:-none}"
lsblk -dno NAME,SIZE,TYPE,MOUNTPOINTS
echo "--- root device ---"
findmnt -no SOURCE,FSTYPE / || true
findmnt -no SOURCE,FSTYPE /run/overlay 2>/dev/null || true
echo "--- swap ---"
swapon --show || true
/usr/libexec/moalgebry-calamares -d -c /etc/calamares-ci
rc=$?
echo "=== ci-install rc=$rc ==="
exit "$rc"
