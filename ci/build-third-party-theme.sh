#!/bin/bash
# Package a third-party GTK theme for this image.
#
# The theme is built from its own source at a pinned commit, its licence and an
# attribution file travel inside the package, and the build refuses an archive that
# carries an executable or a Microsoft-named asset. Nothing here is ours, and the
# package says so.
#
# usage: build-third-party-theme.sh <repo> <commit> <package> <theme-name> <licence> [install-args...]
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

repo=$1; commit=$2; pkg=$3; theme_name=$4; licence=$5; shift 5
install_args=("$@")

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

echo "fetching $repo at $commit..."
curl -sSL -o "$work/src.tar.gz" "https://github.com/$repo/archive/$commit.tar.gz"
tar xzf "$work/src.tar.gz" -C "$work"
src=$(find "$work" -maxdepth 1 -mindepth 1 -type d -name '*-*' | head -1)
[ -n "$src" ] || { echo "the archive has no tree" >&2; exit 1; }

stage="$work/stage"
mkdir -p "$stage/usr/share/themes" "$stage/usr/share/doc/$pkg" "$stage/DEBIAN"

(
    cd "$src"
    # The theme's own installer, into a staging directory rather than the system.
    bash ./install.sh -d "$stage/usr/share/themes" "${install_args[@]}"
)

# Nothing from Microsoft, and nothing that runs.
if find "$stage/usr/share/themes" -iname '*windows*' -o -iname '*microsoft*' | grep -q .; then
    echo "the theme carries a Microsoft-named file; stopping" >&2
    exit 1
fi
if find "$stage/usr/share/themes" -type f -perm -u+x | grep -q .; then
    echo "the theme carries an executable file; stopping" >&2
    find "$stage/usr/share/themes" -type f -perm -u+x >&2
    exit 1
fi
count=$(find "$stage/usr/share/themes" -type f | wc -l)
[ "$count" -gt 100 ] || { echo "the theme built only $count files; stopping" >&2; exit 1; }

install -m 0644 "$src/COPYING" "$stage/usr/share/doc/$pkg/LICENSE"
{
    echo "$theme_name, by the project's authors."
    echo "Source: https://github.com/$repo (built from commit $commit)"
    echo "Licence: $licence (see LICENSE in this directory)."
    echo
    echo "Packaged for Moalgebry as an optional desktop theme. The icons that go with"
    echo "it are Moalgebry's own, drawn for this image and not part of this package."
} > "$stage/usr/share/doc/$pkg/ATTRIBUTION"

cat > "$stage/DEBIAN/control" <<CONTROL
Package: $pkg
Version: 1.0.0
Architecture: all
Maintainer: Moalgebry <moalgebry@users.noreply.github.com>
Section: x11
Priority: optional
Depends: gtk2-engines-murrine | gtk2-engines, gtk2-engines-pixbuf
Description: $theme_name, packaged for Moalgebry
 $theme_name shapes windows and the GNOME Shell for this image. Built from its own
 source at a pinned commit; $licence, with the licence text and an attribution file
 inside the package. The icons are Moalgebry's own.
CONTROL

dpkg-deb --build --root-owner-group "$stage" "packages/${pkg}_1.0.0_all.deb"
echo "$pkg: $count files, $(stat -c %s "packages/${pkg}_1.0.0_all.deb") bytes"
