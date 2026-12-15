#!/bin/bash
set -e
set -o pipefail
set -u

# The visual identity arrives as packages from the design track. Two routes are
# supported and the vendored one is used when .debs are present in this mod:
# that keeps the image buildable before our repository is hosting them, and the
# apt route is what a real user will use once it is.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
shopt -s nullglob
vendored=("$here"/packages/*.deb)

if [[ ${#vendored[@]} -gt 0 ]]; then
    print_ok "Installing ${#vendored[@]} vendored theme packages..."
    # moalgebry-desktop-defaults needs dconf-cli for its own postinst, and the
    # base does not carry it.
    if ! command -v dconf >/dev/null 2>&1; then
        apt update
        apt install -y dconf-cli
    fi
    # Dependency order is handled by dpkg's own unpack/configure pass: unpack
    # everything, then configure, so a package that names another in Depends is
    # satisfied regardless of filename order.
    dpkg --unpack "${vendored[@]}"
    dpkg --configure -a
    judge "Install the vendored theme packages"
elif [[ -n "${MOALGEBRY_THEME_PACKAGE:-}" ]]; then
    print_ok "Installing the theme package from the configured repository..."
    apt update
    # shellcheck disable=SC2086
    apt install -y ${MOALGEBRY_THEME_PACKAGE} --install-recommends
    judge "Install the theme package"
else
    print_ok "No theme packages available; keeping the interim identity."
    exit 0
fi

print_ok "Applying the theme defaults..."
install -d -m 0755 /etc/dconf/db/local.d /etc/dconf/profile
# The profile must list the system database or nothing below takes effect.
cat > /etc/dconf/profile/user <<'EOF'
user-db:user
system-db:local
EOF
# The interim wallpaper and the theme's own wallpaper must not both be present:
# they set the same keys and the later file would silently win.
rm -f /etc/dconf/db/local.d/00-moalgebry
cat > /etc/dconf/db/local.d/10-moalgebry-theme <<EOF
[org/gnome/desktop/interface]
gtk-theme='${MOALGEBRY_GTK_THEME:-Moalgebry}'
icon-theme='${MOALGEBRY_ICON_THEME:-Moalgebry-Win11}'
cursor-theme='${MOALGEBRY_CURSOR_THEME:-Adwaita}'
color-scheme='${MOALGEBRY_COLOR_SCHEME:-prefer-dark}'

[org/gnome/desktop/background]
picture-uri='file://${MOALGEBRY_WALLPAPER:-/usr/share/backgrounds/moalgebry/moalgebry-wallpaper-dark.png}'
picture-uri-dark='file://${MOALGEBRY_WALLPAPER:-/usr/share/backgrounds/moalgebry/moalgebry-wallpaper-dark.png}'
picture-options='zoom'
EOF
if command -v dconf >/dev/null 2>&1; then
    dconf update || true
fi
judge "Apply the theme defaults"
