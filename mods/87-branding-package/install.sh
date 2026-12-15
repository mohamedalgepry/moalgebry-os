#!/bin/bash
set -euo pipefail

src="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/package"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

print_ok "Building the moalgebry-branding package..."
dpkg-deb --root-owner-group --build "$src" "$tmp/moalgebry-branding.deb"
print_ok "Installing the moalgebry-branding package..."
dpkg -i "$tmp/moalgebry-branding.deb"

# Rebuild the dconf database here, in the chroot, where it will actually take:
# package postinst scripts cannot run dconf update reliably without a session.
if command -v dconf >/dev/null 2>&1; then
    dconf update || true
fi
