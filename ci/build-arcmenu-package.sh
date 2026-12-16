#!/usr/bin/env bash
# Package ArcMenu into our archive as gnome-shell-extension-arcmenu.
#
# Upstream (arcmenu/ArcMenu) is not in the Ubuntu archive. v74 declares GNOME
# Shell 45 to 51, which covers the 50 the base ships. The source is vendored under
# mods/91-theme/arcmenu so the package builds without network access, and its two
# runtime dependencies (gir1.2-gmenu-3.0, gnome-menus) are already in the image.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

src=mods/91-theme/arcmenu
version=${ARCMENU_VERSION:-74}
ext_id=arcmenu@arcmenu.com
out=packages/gnome-shell-extension-arcmenu_${version}_all.deb

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ext="$stage/usr/share/gnome-shell/extensions/$ext_id"
install -d "$ext"
cp -r "$src"/. "$ext"/
rm -f "$ext/COPYING"
glib-compile-schemas "$ext/schemas"
install -d "$stage/usr/share/doc/gnome-shell-extension-arcmenu"
cp "$src"/COPYING "$stage/usr/share/doc/gnome-shell-extension-arcmenu/copyright"
install -d "$stage/DEBIAN"
cat > "$stage/DEBIAN/control" <<CONTROL
Package: gnome-shell-extension-arcmenu
Version: $version
Architecture: all
Maintainer: Moalgebry OS maintainers
Section: gnome
Priority: optional
Depends: gnome-shell (>= 45), gir1.2-gmenu-3.0, gnome-menus
Description: ArcMenu, packaged for Moalgebry
 Built from the upstream v$version release, which declares support for GNOME
 Shell 45 to 51; this image runs GNOME Shell 50. Upstream is GPL-2.0 and the
 licence is installed with the package.
CONTROL
dpkg-deb --root-owner-group --build "$stage" "$out"
echo "built $out"
dpkg-deb -f "$out" Package Version
