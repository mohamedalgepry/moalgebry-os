#!/bin/bash
set -e
set -o pipefail
set -u

# Brave is the default browser, from Brave's own apt repository. Firefox is not
# installed as a deb and is not the default; it stays available through the
# snap store, which this image carries.
# curl is part of the base, but do not depend on it silently.
if ! command -v curl >/dev/null 2>&1; then
    apt update
    apt install -y curl
fi

print_ok "Adding Brave's official apt repository..."
keyring=/usr/share/keyrings/brave-browser-archive-keyring.gpg
curl --fail --show-error --location \
    https://brave-browser-apt-release.s3.brave.com/brave-browser-archive-keyring.gpg \
    -o "$keyring"
chmod 0644 "$keyring"
cat > /etc/apt/sources.list.d/brave-browser-release.list <<EOF
deb [signed-by=$keyring] https://brave-browser-apt-release.s3.brave.com/ stable main
EOF
apt update
judge "Add Brave's apt repository"

print_ok "Installing Brave..."
apt install -y brave-browser --install-recommends
judge "Install Brave"

print_ok "Making Brave the default browser..."
if [[ -x /usr/bin/brave-browser ]]; then
    update-alternatives --install /usr/bin/x-www-browser x-www-browser /usr/bin/brave-browser 200 || true
    update-alternatives --set x-www-browser /usr/bin/brave-browser || true
fi
mkdir -p /etc/xdg
cat > /etc/xdg/mimeapps.list <<'EOF'
[Default Applications]
x-scheme-handler/http=brave-browser.desktop
x-scheme-handler/https=brave-browser.desktop
x-scheme-handler/about=brave-browser.desktop
x-scheme-handler/unknown=brave-browser.desktop
text/html=brave-browser.desktop
EOF
judge "Make Brave the default browser"
