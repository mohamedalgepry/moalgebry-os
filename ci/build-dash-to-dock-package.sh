#!/usr/bin/env bash
# Package Dash to Dock into our archive as moalgebry-dash-to-dock.
#
# The image's own dock (ubuntu-dock) cannot hide: its schema carries 46 keys and
# none of them is autohide, while its own code reads settings.autohide. A dock
# that appears when the pointer comes near it needs the extension that has the
# key, and Ubuntu does not package it for 26.04, so it is built here from a
# pinned commit of the upstream repository and published like any other package.
#
# Nothing is compiled: the extension is JavaScript, its schemas are compiled with
# glib-compile-schemas at build time so the package does not depend on the
# directory being writable later.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

commit=${DTD_COMMIT:-829a3b1dcc90cc223518d2a16a7675c142c6807e}
version=${DTD_VERSION:-1.0.0}
uuid=dash-to-dock@micxgx.gmail.com
out=packages/moalgebry-dash-to-dock_${version}_all.deb

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

echo "Fetching dash-to-dock at $commit..."
git clone --quiet https://github.com/ubuntu/dash-to-dock.git "$work/src"
git -C "$work/src" checkout --quiet "$commit"
echo "Checked out $(git -C "$work/src" describe --tags --always 2>/dev/null || echo "$commit")"

# The extension declares which shell versions it supports. A package built for a
# shell it does not name installs and then refuses to load, which looks like a
# broken desktop rather than an incompatible extension.
if ! grep -q '"50"' "$work/src/metadata.json"; then
    echo "dash-to-dock at $commit does not declare support for GNOME Shell 50" >&2
    sed -n '1,12p' "$work/src/metadata.json" >&2
    exit 1
fi
echo "Declares support for GNOME Shell 50"

stage="$work/stage"
ext="$stage/usr/share/gnome-shell/extensions/$uuid"
install -d "$ext" "$stage/DEBIAN" "$stage/usr/share/doc/moalgebry-dash-to-dock"
cp "$work/src"/*.js "$work/src"/metadata.json "$work/src"/Settings.ui "$work/src"/COPYING "$ext"/
cp -r "$work/src/dependencies" "$ext/dependencies"
install -d "$ext/media" && cp "$work/src"/media/*.svg "$ext/media"/
install -d "$ext/schemas" && cp "$work/src"/schemas/*.xml "$ext/schemas"/
glib-compile-schemas "$ext/schemas"
if [ ! -s "$ext/schemas/gschemas.compiled" ]; then
    echo "the schemas did not compile, so the extension cannot read its settings" >&2
    exit 1
fi
install -m 0644 "$work/src/COPYING" "$stage/usr/share/doc/moalgebry-dash-to-dock/copyright"

cat > "$stage/DEBIAN/control" <<CONTROL
Package: moalgebry-dash-to-dock
Version: $version
Architecture: all
Maintainer: Moalgebry OS maintainers
Section: gnome
Priority: optional
Depends: gnome-shell (>= 45)
Description: Dash to Dock for the Mac-shaped look
 Dash to Dock, built from ubuntu/dash-to-dock at $commit, which declares support
 for GNOME Shell 45 through 51. It is here for one reason: it can hide the dock
 until the pointer comes near it, which the image's own dock cannot. It is
 installed but never enabled by default; the Mac-shaped look turns it on and
 turns the other dock off.
CONTROL

dpkg-deb --root-owner-group --build "$stage" "$work/out.deb" >/dev/null
mkdir -p packages && mv "$work/out.deb" "$out"

contents=$(dpkg-deb --contents "$out")
for path in "usr/share/gnome-shell/extensions/$uuid/extension.js" \
            "usr/share/gnome-shell/extensions/$uuid/metadata.json" \
            "usr/share/gnome-shell/extensions/$uuid/schemas/gschemas.compiled"; do
    case "$contents" in
        *"./$path"*) ;;
        *) echo "the package is missing $path" >&2; printf '%s\n' "$contents" >&2; exit 1;;
    esac
done
echo "built $out ($(stat -c%s "$out") bytes)"
