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

# The login screen shows our emblem instead of Ubuntu's, for the greeter and for
# the lock screen. The greeter reads the gdm dconf database; the lock screen
# shows the user's avatar, so the live user gets the emblem as theirs.
print_ok "Putting the emblem on the login screen..."
install -d -m 0755 /etc/dconf/db/gdm.d /etc/gdm3
cat > /etc/dconf/db/gdm.d/50-moalgebry <<'EOF'
[org/gnome/login-screen]
logo='/usr/share/pixmaps/moalgebry-emblem.svg'
EOF
cat > /etc/gdm3/greeter.dconf-defaults <<'EOF'
[org/gnome/login-screen]
logo='/usr/share/pixmaps/moalgebry-emblem.svg'
EOF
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
if command -v dconf >/dev/null 2>&1; then
    dconf update || true
fi
judge "Put the emblem on the login screen"
