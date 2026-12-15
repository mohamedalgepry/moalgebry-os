#!/bin/bash
set -e
set -o pipefail
set -u

# The visual identity is a design deliverable that arrives as packages. This mod
# is the hook: it installs whichever theme package is configured and applies its
# names through dconf defaults. With nothing configured it does nothing, so the
# image builds with the interim identity until the real one exists.
if [[ -z "${MOALGEBRY_THEME_PACKAGE:-}" ]]; then
    print_ok "No theme package configured; keeping the interim identity."
    exit 0
fi

print_ok "Installing the theme package: $MOALGEBRY_THEME_PACKAGE"
apt update
apt install -y "$MOALGEBRY_THEME_PACKAGE" --install-recommends
judge "Install the theme package"

print_ok "Applying the theme defaults..."
install -d -m 0755 /etc/dconf/db/local.d
cat > /etc/dconf/db/local.d/10-moalgebry-theme <<EOF
[org/gnome/desktop/interface]
gtk-theme='${MOALGEBRY_GTK_THEME:-Adwaita-dark}'
icon-theme='${MOALGEBRY_ICON_THEME:-Adwaita}'
cursor-theme='${MOALGEBRY_CURSOR_THEME:-Adwaita}'
color-scheme='${MOALGEBRY_COLOR_SCHEME:-prefer-dark}'

[org/gnome/desktop/background]
picture-uri='file://${MOALGEBRY_WALLPAPER:-/usr/share/backgrounds/moalgebry-default.png}'
picture-uri-dark='file://${MOALGEBRY_WALLPAPER:-/usr/share/backgrounds/moalgebry-default.png}'
picture-options='zoom'
EOF
if command -v dconf >/dev/null 2>&1; then
    dconf update || true
fi
judge "Apply the theme defaults"
