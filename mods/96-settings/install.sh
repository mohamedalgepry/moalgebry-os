#!/bin/bash
set -e
set -o pipefail
set -u

# The settings app: one window for the things a person changes after the first
# day, and the shared program that sets the look.
#
# It installs from the archive, like every other Moalgebry package, so a fix
# reaches an installed machine through the same update path as the rest.

print_ok "Installing Moalgebry settings..."

packages=(/root/packages/moalgebry-settings_*_all.deb /root/packages/moalgebry-settings_*_amd64.deb)
shopt -s nullglob
found=()
for candidate in "${packages[@]}"; do
    [ -e "$candidate" ] && found+=("$candidate")
done
shopt -u nullglob

if [ ${#found[@]} -eq 0 ]; then
    print_error "No moalgebry-settings package in packages/"
    exit 1
fi

# The newest package, not the first one the shell happened to list: packages/ keeps
# the older builds, and the glob puts 0.1.0 first, so this installed a two-version-old
# program while the newer one sat beside it.
newest=$(printf '%s\n' "${found[@]}" | sort -V | tail -1)
print_ok "Installing $(basename "$newest")"
apt install -y --no-install-recommends "$newest"

for path in /usr/bin/moalgebry-settings /usr/bin/moalgebry-look; do
    if [ ! -x "$path" ]; then
        print_error "$path is missing after the install"
        exit 1
    fi
done

# The privileged half and the policy that lets only that path be started with
# pkexec.
install -Dm755 /root/mods/96-settings/files/moalgebry-settings-helper /usr/libexec/moalgebry-settings-helper
install -Dm644 /root/mods/96-settings/files/org.moalgebry.settings.policy \
    /usr/share/polkit-1/actions/org.moalgebry.settings.policy

if [ ! -x /usr/libexec/moalgebry-settings-helper ]; then
    print_error "the settings helper did not install"
    exit 1
fi

judge "Install Moalgebry settings"
