#!/bin/bash
set -e
set -o pipefail
set -u

# Calamares is our installer. The framework comes from the Ubuntu archive; only
# the settings and branding in this directory are ours.
print_ok "Installing Calamares..."
# The cleanup mod wipes the apt lists before the later mods run, so refresh
# them before installing anything here.
apt update
apt install -y calamares --install-recommends
judge "Install Calamares"

print_ok "Building the Moalgebry Calamares settings package..."
src="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/package"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

# Branding images come from our own branding package, which mod 87 installs
# first, so the installer shows the same emblem and lockup as the rest of the
# system rather than a second copy that can drift.
branding="$src/etc/calamares/branding/moalgebry"
for pair in \
    "/usr/share/pixmaps/moalgebry-greeter-logo.png:logo.png" \
    "/usr/share/pixmaps/moalgebry-greeter-logo.png:welcome.png"; do
    from=${pair%%:*}
    to=${pair##*:}
    if [[ -f $from ]]; then
        cp -- "$from" "$branding/$to"
    else
        echo "warning: $from is missing, the installer branding will fall back" >&2
    fi
done

dpkg-deb --root-owner-group --build "$src" "$tmp/moalgebry-calamares-settings.deb"
dpkg -i "$tmp/moalgebry-calamares-settings.deb"
judge "Install the Moalgebry Calamares settings"

# Calamares reads its configuration from /etc/calamares, which the settings
# package owns. The live session starts it through the desktop entry the
# framework ships; no autostart file of ours is needed.
print_ok "Calamares configured with our branding and our install flow."
