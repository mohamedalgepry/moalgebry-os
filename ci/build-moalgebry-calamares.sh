#!/usr/bin/env bash
# Build our separate executable package from signed Ubuntu source metadata.
# The vendor calamares binaries, library packages and plugins are unchanged.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
repo=$PWD
version=3.3.14-0ubuntu25.26.04.1
arch=$(dpkg --print-architecture)
[[ $arch == amd64 && $(. /etc/os-release; echo "$VERSION_CODENAME") == resolute ]]
[[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_ENVIRONMENT:-} == github-hosted ]]
sudo -n true
# Actions runners get signed Ubuntu binary indexes by default; use the very
# same mirror/keyring for the source indexes instead of an unverified tarball.
if [[ -f /etc/apt/sources.list.d/ubuntu.sources ]]; then
    sudo sed -i -E 's/^Types: deb$/Types: deb deb-src/' /etc/apt/sources.list.d/ubuntu.sources
fi
sudo apt-get update
sudo apt-get install -y --no-install-recommends build-essential dpkg-dev patch
sudo apt-get build-dep -y "calamares=$version"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
apt-get source "calamares=$version"
cd calamares-3.3.14
# Apply after Ubuntu's quilt patches. Stop on upstream drift rather than
# silently packaging the unmodified dialog, and never edit the vendor .deb.
patch -p1 --fuzz=0 < "$repo/packages/src/moalgebry-calamares/about-branding.patch"
export DEB_BUILD_OPTIONS='nocheck parallel=3'
dpkg-buildpackage -b -us -uc --no-pre-clean
rebuilt="$work/calamares_${version}_${arch}.deb"
[[ -s $rebuilt ]]
stage="$work/moalgebry"
dpkg-deb -x "$rebuilt" "$work/rebuilt"
install -D -m 0755 "$work/rebuilt/usr/bin/calamares" "$stage/usr/libexec/moalgebry-calamares"
install -D -m 0644 "$repo/packages/src/moalgebry-calamares/about-branding.patch" \
    "$stage/usr/share/doc/moalgebry-calamares/about-branding.patch"
install -D -m 0644 debian/copyright "$stage/usr/share/doc/moalgebry-calamares/copyright"
install -d "$stage/DEBIAN"
cat > "$stage/DEBIAN/control" <<CONTROL
Package: moalgebry-calamares
Version: ${version}+moalgebry1
Architecture: $arch
Maintainer: Moalgebry OS maintainers
Section: utils
Priority: optional
Depends: calamares (= $version)
Description: Calamares entry point with Moalgebry's About title and icon
 The executable uses the same Ubuntu Calamares modules and libraries as the
 original. Its About dialog takes the product name and icon from the branding
 descriptor and retains Calamares credits and copyright notices.
CONTROL
out="$repo/packages/moalgebry-calamares_${version}+moalgebry1_${arch}.deb"
dpkg-deb --root-owner-group --build "$stage" "$out"
dpkg-deb -I "$out"
