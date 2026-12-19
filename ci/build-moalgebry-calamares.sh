#!/usr/bin/env bash
# Build our separate executable package from signed Ubuntu source metadata.
# Use an amd64-only toolchain root: hosted runners also expose amd64v3 indexes.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
repo=$PWD
version=3.3.14-0ubuntu25.26.04.1
arch=$(dpkg --print-architecture)
[[ $arch == amd64 && $(. /etc/os-release; echo "$VERSION_CODENAME") == resolute ]]
[[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_ENVIRONMENT:-} == github-hosted ]]
sudo -n true
sudo apt-get update
sudo apt-get install -y --no-install-recommends debootstrap ubuntu-keyring binutils
work=$(mktemp -d)
root="$work/root"
cleanup() {
    if mountpoint -q "$root/proc"; then sudo umount "$root/proc" || return; fi
    sudo rm -rf -- "$work"
}
trap cleanup EXIT
mirror=http://archive.ubuntu.com/ubuntu
sudo debootstrap --arch=amd64 --variant=minbase --include=ubuntu-keyring,ca-certificates \
    resolute "$root" "$mirror"
sudo mount -t proc proc "$root/proc"
sudo install -d -m 0755 "$root/build-inputs"
sudo install -d -m 0755 -o 1000 -g 1000 "$root/build"
sudo install -m 0644 "$repo/packages/src/moalgebry-calamares/about-branding.patch" "$root/build-inputs/"
# Restrict every Ubuntu index to the general amd64 architecture. Do not reuse
# the host's apt preferences or v3 runtime start files.
printf 'Types: deb deb-src\nURIs: %s\nSuites: resolute resolute-updates resolute-security\nComponents: main universe restricted multiverse\nArchitectures: amd64\nSigned-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg\n' "$mirror" \
    | sudo tee "$root/etc/apt/sources.list.d/moalgebry-amd64.sources"
sudo truncate -s 0 "$root/etc/apt/sources.list"
sudo chroot "$root" env DEBIAN_FRONTEND=noninteractive apt-get update
sudo chroot "$root" env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    build-essential dpkg-dev patch binutils util-linux
sudo chroot "$root" env DEBIAN_FRONTEND=noninteractive apt-get build-dep -y "calamares=$version"
sudo chroot "$root" setpriv --reuid=1000 --regid=1000 --clear-groups env HOME=/build \
    DEB_CFLAGS_APPEND='-march=x86-64 -mtune=generic' \
    DEB_CXXFLAGS_APPEND='-march=x86-64 -mtune=generic' \
    DEB_BUILD_OPTIONS='nocheck parallel=3' bash -seu -- "$version" <<'BUILD'
cd /build
# Fail before the full build if the toolchain links a baseline test binary that
# nonetheless advertises CPU instructions unavailable on ordinary amd64.
printf 'int main(void) { return 0; }\n' | cc -x c - -march=x86-64 -o abi-smoke
readelf -n abi-smoke
if readelf -n abi-smoke | grep -Eq 'x86 ISA needed:.*x86-64-v[234]'; then
    echo 'The amd64 toolchain produced a non-baseline binary' >&2
    exit 1
fi
apt-get source "calamares=$1"
cd calamares-3.3.14
patch -p1 --fuzz=0 < /build-inputs/about-branding.patch
dpkg-buildpackage -b -us -uc --no-pre-clean
BUILD
rebuilt="$root/build/calamares_${version}_${arch}.deb"
[[ -s $rebuilt ]]
stage="$work/moalgebry"
dpkg-deb -x "$rebuilt" "$work/rebuilt"
exe="$work/rebuilt/usr/bin/calamares"
readelf -n "$exe"
if readelf -n "$exe" | grep -Eq 'x86 ISA needed:.*x86-64-v[234]'; then
    echo 'Refusing to package a Calamares executable incompatible with baseline amd64' >&2
    exit 1
fi
install -D -m 0755 "$exe" "$stage/usr/libexec/moalgebry-calamares"
install -D -m 0644 "$repo/packages/src/moalgebry-calamares/about-branding.patch" \
    "$stage/usr/share/doc/moalgebry-calamares/about-branding.patch"
install -D -m 0644 "$root/build/calamares-3.3.14/debian/copyright" "$stage/usr/share/doc/moalgebry-calamares/copyright"
install -d "$stage/DEBIAN"
cat > "$stage/DEBIAN/control" <<CONTROL
Package: moalgebry-calamares
Version: ${version}+moalgebry2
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
out="$repo/packages/moalgebry-calamares_${version}+moalgebry2_${arch}.deb"
dpkg-deb --root-owner-group --build "$stage" "$out"
dpkg-deb -I "$out"
