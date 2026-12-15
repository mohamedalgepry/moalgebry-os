#!/bin/bash
# Test-only: run the unattended install from inside the live session and report
# every step on the serial console, which is where the harness reads it.
set -u
set -x
exec >/dev/ttyS0 2>&1
echo "=== ci-install begin ==="
echo "user: $(id -un)"
echo "display: ${DISPLAY:-none} wayland: ${WAYLAND_DISPLAY:-none}"
lsblk -dno NAME,SIZE,TYPE
calamares -d -c /etc/calamares-ci
rc=$?
echo "=== ci-install rc=$rc ==="
exit "$rc"
