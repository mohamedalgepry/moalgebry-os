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
# The installer speaks the language of the session that starts it, and this script
# is started by the test session, which inherits nothing from /etc/default/locale.
# The image's own default locale is read here so a build asked for in Arabic gets an
# installer in Arabic: the first run of this test had locale=ar_SA.UTF-8 on the
# kernel command line and an installer in English on every screen.
if [ -r /etc/default/locale ]; then
    set -a
    . /etc/default/locale
    set +a
    export LANG LANGUAGE
    export LC_ALL="${LANG}"
    echo "installer language: ${LANG:-unset}"
fi
QT_QUICK_CONTROLS_CONF=/etc/calamares/qtquickcontrols2.conf /usr/libexec/moalgebry-calamares -d -c /etc/calamares-ci
rc=$?
echo "=== ci-install rc=$rc ==="
exit "$rc"
