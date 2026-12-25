#!/bin/bash
set -euo pipefail

src="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/package"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

print_ok "Building the moalgebry-branding package..."
dpkg-deb --root-owner-group --build "$src" "$tmp/moalgebry-branding.deb"
print_ok "Installing the moalgebry-branding package..."
dpkg -i "$tmp/moalgebry-branding.deb"

# Rebuild the dconf database here, in the chroot, where it will actually take:
# package postinst scripts cannot run dconf update reliably without a session.
if command -v dconf >/dev/null 2>&1; then
    dconf update || true
fi

# The system's own identity. /usr/lib/os-release is the real file and
# /etc/os-release is a symlink to it on Ubuntu, so both are written: About, the
# login screen and anything else that asks the system what it is should answer
# with our name, not Ubuntu's. ID and VERSION_ID stay Ubuntu's because apt,
# snaps and every package that asks "which distribution is this" depend on them.
print_ok "Branding the system identity..."
for f in /usr/lib/os-release /etc/os-release; do
    [ -e "$f" ] || continue
    sed -i \
        -e 's/^NAME=.*/NAME="Moalgebry"/' \
        -e 's/^PRETTY_NAME=.*/PRETTY_NAME="Moalgebry 0.1"/' \
        -e 's/^VERSION=.*/VERSION="0.1 (built on Ubuntu 26.04 LTS)"/' \
        -e 's#^LOGO=.*#LOGO="/usr/share/pixmaps/moalgebry-emblem.svg"#' \
        "$f"
    grep -q '^LOGO=' "$f" || printf 'LOGO="/usr/share/pixmaps/moalgebry-emblem.svg"\n' >> "$f"
done
judge "Set the system identity"

# The login screen's wallpaper and colours come from moalgebry-login-defaults,
# which writes GDM's own greeter database. The old org/gnome/login-screen "logo"
# key does not exist in GNOME 50 (branding moved to com.ubuntu.login-screen), so
# nothing here writes it: the emblem reaches the login screen through the
# wallpaper. The lock screen shows the user's avatar, so the live user gets the
# emblem as theirs.
print_ok "Putting the emblem on the lock screen..."
if [[ -f /usr/share/icons/hicolor/128x128/apps/moalgebry-emblem.png ]]; then
    install -d -m 0755 /var/lib/AccountsService/icons /var/lib/AccountsService/users
    install -m 0644 /usr/share/icons/hicolor/128x128/apps/moalgebry-emblem.png \
        /var/lib/AccountsService/icons/live
    cat > /var/lib/AccountsService/users/live <<'EOF'
[User]
Icon=/var/lib/AccountsService/icons/live
SystemAccount=false
EOF
fi
# The language belongs to the account as well as to the system: the greeter asks
# AccountsService for this user's language first, and starts the session in the
# system default only when the account names none. Written whether or not the
# emblem was there, because a missing icon must not cost the language.
if [ -r /etc/default/locale ] && [ -d /var/lib/AccountsService/users ]; then
    live_language="$(sed -n 's/^LANG=//p' /etc/default/locale | head -1)"
    if [ -n "$live_language" ]; then
        if grep -q '^Language=' /var/lib/AccountsService/users/live 2>/dev/null; then
            sed -i "s|^Language=.*|Language=${live_language}|" /var/lib/AccountsService/users/live
        else
            printf 'Language=%s\n' "$live_language" >> /var/lib/AccountsService/users/live
        fi
        print_ok "The live account starts in ${live_language}"
    fi
fi
if command -v dconf >/dev/null 2>&1; then
    dconf update || true
fi
judge "Put the emblem on the lock screen"
