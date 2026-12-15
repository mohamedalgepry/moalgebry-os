#!/bin/bash
# Test-only: run the unattended install from inside the live session and report
# every step on the serial console, which is where the harness reads it.
set -u
exec >/dev/ttyS0 2>&1
echo "=== ci-install begin ==="
echo "disk: $(lsblk -dno NAME,SIZE,TYPE | tr '\n' ' ')"
calamares -d -c /etc/calamares-ci
rc=$?
echo "=== ci-install rc=$rc ==="
exit "$rc"
