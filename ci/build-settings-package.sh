#!/bin/bash
# Build the settings package from the Rust tree.
#
# The build happens here and not in the image build: the image's chroot has no
# Rust toolchain, and a package is a build product of this repository, the same as
# every other Moalgebry package in packages/.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

version=$(sed -n 's/^version = "\(.*\)"/\1/p' rust/Cargo.toml | head -1)
[ -n "$version" ] || { echo "no version in rust/Cargo.toml" >&2; exit 1; }

arch=$(dpkg --print-architecture)

(
    cd rust
    cargo build --release --locked 2>/dev/null || cargo build --release
)

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
install -Dm755 rust/target/release/moalgebry-settings "$stage/usr/bin/moalgebry-settings"
install -Dm755 rust/target/release/moalgebry-look "$stage/usr/bin/moalgebry-look"
install -Dm644 rust/moalgebry-settings.desktop \
    "$stage/usr/share/applications/moalgebry-settings.desktop"

mkdir -p "$stage/DEBIAN"
cat > "$stage/DEBIAN/control" <<CONTROL
Package: moalgebry-settings
Version: $version
Architecture: $arch
Maintainer: Moalgebry <moalgebry@users.noreply.github.com>
Depends: libgtk-4-1, libadwaita-1-0, python3
Section: admin
Priority: optional
Description: Settings for Moalgebry OS
 One window for the things a person changes after the first day: the desktop's
 look and colour scheme, compressed swap in memory, fingerprint sign-in, face
 sign-in and the boot screen. It also carries moalgebry-look, the program that
 sets the desktop's look, which the welcome window calls.
CONTROL

# The two programs link against the system's GTK and libadwaita; nothing is
# bundled, so a security update to either reaches this package too.
dpkg-deb --build --root-owner-group "$stage" "packages/moalgebry-settings_${version}_${arch}.deb"
ls -l "packages/moalgebry-settings_${version}_${arch}.deb"
