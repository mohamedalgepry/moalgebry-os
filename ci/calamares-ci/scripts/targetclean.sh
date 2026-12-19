#!/bin/sh
# The live session's user must not survive into the installed system.
#
# mods/86-live-session creates "live" at uid 1000 with no password, sudo, adm and
# lpadmin, a NOPASSWD sudoers drop-in, and GDM autologin. That is right for a live
# session and wrong on an installed machine: it would be a passwordless
# administrator that logs itself in.
#
# A script rather than inline command text, because this text contains awk fields:
# Calamares substitutes ${...}-style variables in a shellprocess command and
# refused to run this one at all - "Missing variables: QList("3", "3", "1", "3",
# "7")" - which failed the install at job 32 of 33, after the bootloader was
# written and before the target was unmounted.
#
# It runs outside the target and chroots in, because the script has to exist
# somewhere the target cannot see: /etc/calamares-ci lives in the live system only.
set -u

fail() { echo "$*"; exit 1; }

target=""
for candidate in /tmp/calamares-root-*; do
    [ -d "$candidate" ] && target="$candidate" && break
done
[ -n "$target" ] || fail "no target root mounted: there is nothing to clean."
echo "target root: $target"

if grep -q '^live:' "$target/etc/passwd" 2>/dev/null; then
    echo "the live account is in the target; removing it"
else
    echo "no live account in the target"
fi
chroot "$target" userdel -r live >/dev/null 2>&1 || true
chroot "$target" groupdel live >/dev/null 2>&1 || true
rm -f "$target/etc/sudoers.d/90-live" "$target/etc/sudoers.d/live"
rm -rf "$target/home/live"
if [ -f "$target/etc/gdm3/custom.conf" ]; then
    sed -i '/^[[:space:]]*AutomaticLogin/d' "$target/etc/gdm3/custom.conf"
fi
rm -f "$target"/etc/gdm3/custom.conf.d/*autologin* 2>/dev/null || true

if chroot "$target" dpkg-query -W -f='${Status}' moalgebry-proprietary-drivers 2>/dev/null | grep -qx 'install ok installed'; then
    echo "ci-target: driver helper installed"
else
    echo "ci-target: driver helper absent"
fi

echo "=== target accounts (uid 1000 and up) ==="
awk -F: '$3 >= 1000 && $3 < 65534 {print "  " $1 ":" $3 ":" $7}' "$target/etc/passwd"
echo "=== target /etc/sudoers.d ==="
ls -1 "$target/etc/sudoers.d" 2>/dev/null | sed 's/^/  /'
echo "=== target gdm autologin ==="
if grep -ri 'automaticlogin' "$target/etc/gdm3/" 2>/dev/null; then :; else echo "  (none)"; fi

echo "=== live user in the target ==="
if grep -q '^live:' "$target/etc/passwd" 2>/dev/null; then
    fail "  LIVE USER STILL PRESENT"
fi
if [ -e "$target/etc/sudoers.d/90-live" ]; then
    fail "  LIVE SUDOERS DROP-IN STILL PRESENT"
fi
if [ -d "$target/home/live" ]; then
    fail "  /home/live STILL PRESENT"
fi
echo "  absent, and no sudoers drop-in for it"
