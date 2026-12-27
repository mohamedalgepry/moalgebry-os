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

# The installer must not be offered on an installed machine: a person who finds
# "Install System" in the grid would try to install a system over the one they are
# using. It stays in the live session, where it is the whole point, and it is hidden
# here in the target only. NoDisplay is what the application grid reads, and it is put
# inside [Desktop Entry] rather than appended, because a line after another group is a
# key of that group.
hide_entry() {  # $1 = desktop file name without .desktop
    entry="$target/usr/share/applications/$1.desktop"
    if [ -f "$entry" ]; then
        sed -i '/^NoDisplay=/d' "$entry"
        sed -i '/^\[Desktop Entry\]/a NoDisplay=true' "$entry"
        echo "hidden on the installed system: $1"
    else
        echo "no entry to hide: $1"
    fi
}

# The installer, because a person who finds it in the grid would start an install over
# the system they are using. It stays in the live session, where it is the whole point.
hide_entry calamares
# The updater is one of three ways to update and it is a metapackage dependency, so it
# is hidden rather than removed: Software is the one window for updating, and the
# background updater keeps working without this entry.
hide_entry update-manager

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
