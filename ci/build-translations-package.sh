#!/bin/bash
# Builds moalgebry-translations-ar: the Arabic strings GNOME Software's own
# catalogue is missing, merged into the catalogue that ships.
#
# Merge, never replace. The file this package installs is the catalogue from
# gnome-software-common with the additions in translations/ar/ applied on top, so
# every Arabic string the package already had stays exactly as it was.
#
# It owns a path another package owns, which is why the package diverts it: see
# the preinst and postrm written below, and the README inside it.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
version="${1:-1.0.0}"
base=/usr/share/locale/ar/LC_MESSAGES/gnome-software.mo
source_package=gnome-software-common

[ -f "$base" ] || {
    echo "no $base: install $source_package first, it is the catalogue this merges into" >&2
    exit 1
}

stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT

install -d "$stage/DEBIAN" \
    "$stage/usr/share/locale/ar/LC_MESSAGES" \
    "$stage/usr/share/doc/moalgebry-translations-ar"

python3 "$here/ci/merge-mo.py" "$base" "$here/translations/ar/gnome-software.po" \
    "$stage/usr/share/locale/ar/LC_MESSAGES/gnome-software.mo"

# What the package is for, in the package, so the next person does not have to find
# this script to know why a translation file is diverted.
cat >"$stage/usr/share/doc/moalgebry-translations-ar/README" <<'EOF'
Arabic strings GNOME Software's own catalogue is missing.

GNOME Software shows its update reminder in English on an Arabic desktop: its
Arabic catalogue does not translate "Updates Are Out of Date" or "Please check
for available updates". This package installs that catalogue with those two
strings translated, and with every string it already had kept as it was.

The catalogue belongs to gnome-software-common. This package diverts that file,
so an upgrade of gnome-software-common writes its new catalogue beside ours
instead of over it:

    /usr/share/locale/ar/LC_MESSAGES/gnome-software.mo            ours
    /usr/share/locale/ar/LC_MESSAGES/gnome-software.mo.moalgebry  the package's

Our two strings keep working after such an upgrade. New Arabic strings that
arrive in a later gnome-software-common wait in the diverted file until this
package is rebuilt: run ci/build-translations-package.sh with a higher version
and it merges the newer catalogue. Removing this package restores the file the
package shipped.

To add a string: add an msgid/msgstr pair to translations/ar/gnome-software.po
and rebuild.
EOF

cat >"$stage/usr/share/doc/moalgebry-translations-ar/copyright" <<'EOF'
The translations added by this package: Moalgebry, GPL-3.0-or-later.
The catalogue they are merged into comes from gnome-software, GPL-3.0-or-later,
and keeps its own authors' work unchanged.
EOF

cat >"$stage/DEBIAN/control" <<EOF
Package: moalgebry-translations-ar
Version: $version
Architecture: all
Maintainer: Moalgebry <moalgebry@users.noreply.github.com>
Section: localization
Priority: optional
Depends: $source_package
Description: Arabic strings GNOME Software's catalogue is missing
 GNOME Software's Arabic catalogue does not translate its update reminder, so an
 Arabic desktop shows it in English. This package installs that catalogue with
 those strings translated and every existing translation kept.
EOF

cat >"$stage/DEBIAN/preinst" <<'EOF'
#!/bin/sh
set -e
file=/usr/share/locale/ar/LC_MESSAGES/gnome-software.mo
if [ -e "$file" ]; then
    dpkg-divert --package moalgebry-translations-ar --divert "$file.moalgebry" --rename "$file"
else
    dpkg-divert --package moalgebry-translations-ar --divert "$file.moalgebry" --no-rename "$file"
fi
EOF

cat >"$stage/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
case "$1" in
    remove|purge)
        dpkg-divert --package moalgebry-translations-ar --remove --rename \
            /usr/share/locale/ar/LC_MESSAGES/gnome-software.mo || true
        ;;
esac
EOF

chmod 0755 "$stage/DEBIAN/preinst" "$stage/DEBIAN/postrm"
install -d "$here/packages"
dpkg-deb --build --root-owner-group "$stage" \
    "$here/packages/moalgebry-translations-ar_${version}_all.deb"
ls -l "$here/packages/moalgebry-translations-ar_${version}_all.deb"
