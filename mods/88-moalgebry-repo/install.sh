#!/bin/bash
set -e
set -o pipefail
set -u

# Our own apt repository carries only what is ours. The base, security and
# everything else stay on the Ubuntu archive, which the builder configures
# before the mods run. With MOALGEBRY_REPO_URL empty the image is built with no
# repository of ours at all, which is the honest state until one exists.
if [[ -z "${MOALGEBRY_REPO_URL:-}" ]]; then
    print_ok "No moalgebry repository configured; this image uses the Ubuntu archive only."
    exit 0
fi

print_ok "Wiring the moalgebry apt repository ($MOALGEBRY_REPO_URL)..."
keyring=/usr/share/keyrings/moalgebry-archive-keyring.gpg
if [[ -n "${MOALGEBRY_REPO_KEY_URL:-}" ]]; then
    curl --fail --show-error --location "$MOALGEBRY_REPO_KEY_URL" |
        sed '1s/^\xEF\xBB\xBF//' | gpg --dearmor > "$keyring"
    judge "Fetch the moalgebry archive keyring"
fi
mkdir -p /etc/apt/sources.list.d
cat > /etc/apt/sources.list.d/moalgebry.sources <<EOF
Types: deb
URIs: $MOALGEBRY_REPO_URL
Suites: ${MOALGEBRY_REPO_SUITE:-stable}
Components: main
Architectures: $(dpkg --print-architecture)
Signed-By: $keyring
EOF
judge "Write the moalgebry apt source"

# Pin only the names we own to our repository, and nothing else. Ubuntu keeps
# the default priority for every other package, so a stale copy of an Ubuntu
# package can never shadow the archive and security updates keep coming from
# Ubuntu.
repo_host=$(printf '%s' "$MOALGEBRY_REPO_URL" | sed -E 's#^[a-z]+://([^/:]+).*#\1#')
cat > /etc/apt/preferences.d/moalgebry <<EOF
Package: moalgebry-*
Pin: origin "$repo_host"
Pin-Priority: 1001

Package: moalgebry
Pin: origin "$repo_host"
Pin-Priority: 1001
EOF
judge "Write the moalgebry apt pin"
