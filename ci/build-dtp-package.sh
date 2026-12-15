#!/usr/bin/env bash
# Package Dash to Panel into our archive as gnome-shell-extension-dashtopanel.
#
# Upstream (home-sweet-gnome/dash-to-panel) is not in the Ubuntu archive and the
# desktop defaults enable its uuid, so we carry it. v74 is the release that
# declares GNOME Shell 46 to 51, which covers the 50 the base ships. The source
# is vendored under mods/91-theme/dash-to-panel so the package is reproducible
# without network access, and this script turns it into a .deb in packages/ the
# same way any other package we ship gets there.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

src=mods/91-theme/dash-to-panel
# metadata.json carries 9999, the value upstream keeps on its development head;
# the vendored source is the v74 tag, so the release number is named here.
version=${DTP_VERSION:-74}
ext_id=dash-to-panel@jderose9.github.com
out=packages/gnome-shell-extension-dashtopanel_${version}_all.deb

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ext="$stage/usr/share/gnome-shell/extensions/$ext_id"
install -d "$ext"
cp -r "$src"/src/. "$ext"/
cp -r "$src"/ui "$src"/schemas "$ext"/
cp "$src"/metadata.json "$src"/COPYING "$ext"/
# metadata.json on upstream's head says 9999, which the running session then
# shows in an update notification. The package is v74, so the installed
# extension says 74 too.
python3 - "$ext/metadata.json" "$version" <<'EOF'
import json, sys
path, version = sys.argv[1], sys.argv[2]
with open(path) as handle:
    meta = json.load(handle)
meta["version"] = int(version)
with open(path, "w") as handle:
    json.dump(meta, handle, indent=2)
    handle.write("\n")
EOF
glib-compile-schemas "$ext/schemas"
install -d "$stage/usr/share/doc/gnome-shell-extension-dashtopanel"
cp "$src"/COPYING "$stage/usr/share/doc/gnome-shell-extension-dashtopanel/copyright"
install -d "$stage/DEBIAN"
cat > "$stage/DEBIAN/control" <<EOF
Package: gnome-shell-extension-dashtopanel
Version: $version
Architecture: all
Maintainer: Moalgebry OS maintainers
Section: gnome
Priority: optional
Depends: gnome-shell (>= 46)
Description: Dash to Panel, packaged for Moalgebry
 Built from the upstream v$version tag, which declares support for GNOME Shell
 46 to 51; this image runs GNOME Shell 50. Upstream is GPL-2.0 and the licence
 is installed with the package.
EOF
dpkg-deb --root-owner-group --build "$stage" "$out"
echo "built $out"
dpkg-deb -f "$out" Package Version
