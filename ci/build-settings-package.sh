#!/bin/bash
# Build the settings package from the Rust workspace.
#
# The build happens here and not in the image build: the image's chroot has no
# Rust toolchain, and a package is a build product of this repository, the same as
# every other Moalgebry package in packages/.
#
# Three parts travel in one package because they are one program: the window, the
# daemon it asks, and the rules that say who may ask. Splitting them into separate
# packages would let a machine end up with a window whose daemon is missing, which
# looks like a broken window rather than a missing piece.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

version=$(sed -n 's/^version = "\(.*\)"/\1/p' rust/Cargo.toml | head -1)
[ -n "$version" ] || { echo "no version in rust/Cargo.toml" >&2; exit 1; }

arch=$(dpkg --print-architecture)

(
    cd rust
    cargo build --release --workspace 2>&1 | tail -20
)

# The decisions are testable without a machine, so they are tested before they are
# packaged: a plan that forgets its warning, or a unit name that becomes a second
# command, fails here rather than on someone's desktop.
cargo test --release --manifest-path rust/Cargo.toml -p moalgebry-core 2>&1 | tail -20

# And the daemon has to start, find its modules and plan a change without running
# anything. A package whose daemon cannot do that much is not worth shipping.
rust/target/release/moalgebry-settingsd --selftest

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
install -Dm755 rust/target/release/moalgebry-settings "$stage/usr/bin/moalgebry-settings"
install -Dm755 rust/target/release/moalgebry-look "$stage/usr/bin/moalgebry-look"
install -Dm755 rust/target/release/moalgebry-settingsd "$stage/usr/libexec/moalgebry-settingsd"
install -Dm644 rust/ui/moalgebry-settings.desktop \
    "$stage/usr/share/applications/moalgebry-settings.desktop"

# The three files that let the window reach the daemon: the bus name, the policy
# that only root may own it, and one polkit action per verb.
install -Dm644 rust/data/org.moalgebry.Settings1.conf \
    "$stage/usr/share/dbus-1/system.d/org.moalgebry.Settings1.conf"
install -Dm644 rust/data/org.moalgebry.Settings1.service \
    "$stage/usr/share/dbus-1/system-services/org.moalgebry.Settings1.service"
install -Dm644 rust/data/org.moalgebry.Settings1.policy \
    "$stage/usr/share/polkit-1/actions/org.moalgebry.Settings1.policy"

mkdir -p "$stage/DEBIAN"
cat > "$stage/DEBIAN/control" <<CONTROL
Package: moalgebry-settings
Version: $version
Architecture: $arch
Maintainer: Moalgebry <moalgebry@users.noreply.github.com>
Depends: libgtk-4-1, libadwaita-1-0, polkitd, dbus, systemd
Section: admin
Priority: optional
Description: Settings for Moalgebry OS
 One window for the things a person changes after the first day. The window has no
 privileges: it asks moalgebry-settingsd, which runs as root, asks polkit for the
 exact action, runs it and writes it to the operation log. It also carries
 moalgebry-look, the program that sets the desktop's look.
CONTROL

dpkg-deb --build --root-owner-group "$stage" "packages/moalgebry-settings_${version}_${arch}.deb"
ls -l "packages/moalgebry-settings_${version}_${arch}.deb"
