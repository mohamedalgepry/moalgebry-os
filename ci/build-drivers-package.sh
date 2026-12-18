#!/usr/bin/env bash
# Build the package the installer's proprietary-drivers choice installs.
#
# It carries no files: its whole job is its postinst, which runs ubuntu-drivers
# autoinstall inside the target while the installer still has the system mounted.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
src=packages/src/moalgebry-proprietary-drivers
version=$(sed -n 's/^Version: //p' "$src/DEBIAN/control")
out="packages/moalgebry-proprietary-drivers_${version}_all.deb"
dpkg-deb --root-owner-group --build "$src" "$out"
dpkg-deb -c "$out" >/dev/null
echo "built $out"
