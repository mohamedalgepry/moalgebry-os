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
if [[ -f /root/moalgebry-repo.env ]]; then
    # shellcheck disable=SC1091
    . /root/moalgebry-repo.env
fi
# Every package this mod installs, in one list, so both routes install the same
# set and the archive route can be read as exactly what a user's machine does.
theme_packages=(
    moalgebry-gtk-theme
    moalgebry-icons-win11
    moalgebry-icons-win10
    moalgebry-icons-fluent
    moalgebry-icons-flat
    moalgebry-wallpapers
    moalgebry-fonts
    moalgebry-desktop-defaults
)
# The theme packages live once, in the repository's packages/ directory, which
# the builder copies into the chroot. The mod-local directory is kept as a
# fallback for building a single mod outside the full image.
vendored=(/root/packages/moalgebry-*.deb "$here"/packages/*.deb)

# moalgebry-desktop-defaults needs dconf-cli for its own postinst, and the base
# does not carry it. Both routes need it, so it comes first either way.
if ! command -v dconf >/dev/null 2>&1; then
    apt update
    apt install -y dconf-cli
fi

if [[ -n "${MOALGEBRY_REPO_URL:-}" ]]; then
    print_ok "Installing the theme packages from our own archive..."
    apt update
    apt install -y "${theme_packages[@]}"
    judge "Install the theme packages from the moalgebry archive"
    # Say where they came from, so the build log answers the question later.
    for pkg in "${theme_packages[@]}"; do
        origin=$(apt-cache policy "$pkg" | awk '/Installed:/{print $2}')
        printf '  %s %s\n' "$pkg" "$origin"
    done
elif [[ ${#vendored[@]} -gt 0 ]]; then
    print_ok "Installing ${#vendored[@]} vendored theme packages..."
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

# Dash to Panel is ours to carry: it is not in the Ubuntu archive, and the
# desktop defaults enable its uuid. Built here from the vendored upstream
# release so the package is ours and reproducible.
dash_dir="$here/dash-to-panel"
if [[ -d $dash_dir ]]; then
    print_ok "Building gnome-shell-extension-dashtopanel from vendored upstream..."
    if ! command -v glib-compile-schemas >/dev/null 2>&1; then
        apt update
        apt install -y libglib2.0-bin
    fi
    ext_id="dash-to-panel@jderose9.github.com"
    stage=$(mktemp -d)
    ext="$stage/usr/share/gnome-shell/extensions/$ext_id"
    install -d "$ext"
    cp -r "$dash_dir"/src/. "$ext"/
    cp -r "$dash_dir"/ui "$ext"/ui
    cp -r "$dash_dir"/schemas "$ext"/schemas
    cp "$dash_dir"/metadata.json "$dash_dir"/COPYING "$ext"/
    glib-compile-schemas "$ext/schemas"
    install -d "$stage/usr/share/doc/gnome-shell-extension-dashtopanel"
    cp "$dash_dir"/COPYING "$stage/usr/share/doc/gnome-shell-extension-dashtopanel/copyright"
    install -d "$stage/DEBIAN"
    cat > "$stage/DEBIAN/control" <<EOF
Package: gnome-shell-extension-dashtopanel
Version: 74
Architecture: all
Maintainer: Moalgebry OS maintainers
Section: gnome
Priority: optional
Depends: gnome-shell (>= 46)
Description: Dash to Panel, packaged for Moalgebry
 Built from the upstream v74 release, which declares support for GNOME Shell
 46 to 51; this image runs GNOME Shell 50. Upstream is GPL-2.0 and the licence
 is installed with the package.
EOF
    dpkg-deb --root-owner-group --build "$stage" "$here/dash-to-panel.deb"
    dpkg -i "$here/dash-to-panel.deb"
    rm -rf "$stage"
    judge "Build and install Dash to Panel"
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

# The proof that the extension loaded, not merely installed: the running session
# writes its extension list to the serial console, where the harness reads it.
print_ok "Adding the session report for the boot check..."
install -d /etc/xdg/autostart
cat > /etc/xdg/autostart/moalgebry-ci-report.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=Moalgebry CI report
Exec=sh -c "sleep 20; { echo '=== extensions ==='; gnome-extensions list --enabled; echo '=== shell ==='; gnome-shell --version; } > /dev/ttyS0 2>&1 || true"
X-GNOME-Autostart-enabled=true
NoDisplay=true
EOF
judge "Add the session report"
