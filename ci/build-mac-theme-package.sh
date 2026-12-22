#!/bin/bash
# Build the Mac-shaped theme package from WhiteSur.
#
# WhiteSur is MIT licensed and its source is public; the licence text and an
# attribution file travel inside the package, because the licence requires both to
# be passed on. Nothing here is Apple's: the archive is checked for that before the
# package is built, and for anything executable.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

version=1.0.0
pkg=moalgebry-theme-mac
source_url=https://github.com/vinceliuice/WhiteSur-gtk-theme
upstream=$(mktemp -d)
stage=$(mktemp -d)
trap 'rm -rf "$upstream" "$stage"' EXIT

echo "fetching WhiteSur..."
curl -sSL -o "$upstream/whitesur.tar.gz" "$source_url/archive/refs/heads/master.tar.gz"
tar xzf "$upstream/whitesur.tar.gz" -C "$upstream"
root=$(find "$upstream" -maxdepth 1 -type d -name 'WhiteSur-gtk-theme-*' | head -1)
[ -n "$root" ] || { echo "the WhiteSur archive has no tree in it" >&2; exit 1; }

# Nothing from Apple, and nothing that runs. A theme is stylesheets and images.
if tar tJf "$root/release/WhiteSur-Dark.tar.xz" | grep -qiE 'apple|macos'; then
    echo "the theme carries an Apple-named asset; stopping" >&2
    exit 1
fi
if tar tvJf "$root/release/WhiteSur-Dark.tar.xz" | awk '$1 ~ /^-/ && $1 ~ /x/ {found=1} END {exit !found}'; then
    echo "the theme carries an executable file; stopping" >&2
    exit 1
fi

install -d "$stage/usr/share/themes" "$stage/usr/share/doc/$pkg"
for variant in WhiteSur-Dark WhiteSur-Light; do
    tar xJf "$root/release/$variant.tar.xz" -C "$stage/usr/share/themes"
done
install -m 0644 "$root/COPYING" "$stage/usr/share/doc/$pkg/LICENSE"
cat > "$stage/usr/share/doc/$pkg/ATTRIBUTION" <<'TEXT'
WhiteSur GTK theme, by vinceliuice and the WhiteSur developers.
Source: https://github.com/vinceliuice/WhiteSur-gtk-theme
Licence: MIT (see LICENSE in this directory).

Shipped in Moalgebry as the Mac-shaped desktop theme, which sets the shape of
windows, buttons and the GNOME Shell interface. The icon set that goes with it is
Moalgebry-Mac, drawn for this image and not part of WhiteSur.

This is the theme the "AZ OS 3D" icon set on gnome-look.org is built on; that set
is not included here.
TEXT

mkdir -p "$stage/DEBIAN"
cat > "$stage/DEBIAN/control" <<CONTROL
Package: $pkg
Version: $version
Architecture: all
Maintainer: Moalgebry <moalgebry@users.noreply.github.com>
Section: x11
Priority: optional
Depends: gtk2-engines-murrine | gtk2-engines, gtk2-engines-pixbuf
Description: Mac-shaped desktop theme for Moalgebry
 WhiteSur, the Mac-shaped GTK and GNOME Shell theme, packaged for this image: the
 shape of windows, buttons and the shell. MIT licensed, with its licence and an
 attribution file inside the package. The icons are Moalgebry-Mac, drawn here.
CONTROL

dpkg-deb --build --root-owner-group "$stage" "packages/${pkg}_${version}_all.deb"
ls -l "packages/${pkg}_${version}_all.deb"
