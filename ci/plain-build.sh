#!/usr/bin/env bash
# Build the plain-Ubuntu image and prove it boots, on a disposable runner.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
export PATH=/usr/bin:/bin:$PATH
export DEBIAN_FRONTEND=noninteractive

if [[ ${1:-} == --check ]]; then
    bash -n "$0" build.sh args.sh clean_all.sh mods/*/install.sh
    grep -Fxq 'export TARGET_UBUNTU_VERSION="resolute"' args.sh
    echo 'Static checks passed; no ISO or VM was run.'
    exit 0
fi
build_only=0
if [[ ${1:-} == --build-only ]]; then
    build_only=1
    shift
fi
[[ $# == 0 && ${GITHUB_ACTIONS:-} == true && ${RUNNER_ENVIRONMENT:-} == github-hosted ]] || {
    echo 'Run this build only on a disposable GitHub-hosted runner.' >&2; exit 2;
}
[[ $(dpkg --print-architecture) == amd64 && -d /run/systemd/system ]]
sudo -n true

sudo rm -rf /usr/local/lib/android /usr/share/dotnet /opt/ghc
sudo apt-get update
sudo apt-get install -y --no-install-recommends lsb-release locales gettext \
    debootstrap squashfs-tools xorriso mtools isolinux syslinux-common \
    grub-common grub-pc-bin grub-efi-amd64-bin dosfstools gpg curl \
    qemu-system-x86 qemu-utils python3
sudo locale-gen en_US.UTF-8
[[ $(lsb_release -cs) == resolute ]]

# The settings run installs a real AppImage on the installed system and takes it
# off again. The file comes from the program's own release page, with its checksum
# pinned, and it is staged into this image only: the ISO this job builds is a test
# machine that is thrown away, not a release.
if [[ ${MOALGEBRY_CI_SETTINGS:-0} == 1 ]]; then
    appimage_name=qView-7.1-x86_64.AppImage
    appimage_sha256=f02db7a00a689a9ded6bcbd9be5b9d3ea0379b7c5123f8bfaac4749025a6051a
    curl -sSL -o "/tmp/$appimage_name" \
        "https://github.com/jurplel/qView/releases/download/7.1/$appimage_name"
    echo "$appimage_sha256  /tmp/$appimage_name" | sha256sum -c -
    export MOALGEBRY_CI_APPIMAGE="/tmp/$appimage_name"
    echo "MOALGEBRY_CI_APPIMAGE_NAME=$appimage_name" >> "${GITHUB_ENV:-/dev/null}"
fi
make
shopt -s nullglob
isos=(dist/*-amd64.iso)
[[ ${#isos[@]} == 1 && -s ${isos[0]} ]]
iso=${isos[0]}
sha256sum "$iso"

manifest=image/LiveOS/filesystem.manifest
[[ -s $manifest ]]
failures=0
if grep -qE '^anduinos-' "$manifest"; then
    echo 'FAIL: vendor packages are present in the image:'
    grep -E '^anduinos-' "$manifest" || true
    failures=$((failures + 1))
else
    echo 'PASS: no anduinos package in the image'
fi
if [[ ${MOALGEBRY_CI_KEEP_KDUMP:-0} == 1 && ${MOALGEBRY_CI_INSTALL:-0} == 1 ]]; then
    if ! grep -q '^kdump-tools ' "$manifest"; then
        echo 'FAIL: the comparison baseline is missing kdump-tools'
        failures=$((failures + 1))
    fi
elif grep -q '^kdump-tools ' "$manifest"; then
    echo 'FAIL: kdump-tools must not be shipped'
    failures=$((failures + 1))
fi
# Our own packages, named. A release is only worth publishing if the things it is
# meant to carry are actually in it, and the manifest is the list the image was
# built from rather than an intention.
for package in moalgebry-settings moalgebry-icons-win11 moalgebry-icons-win10 moalgebry-dash-to-dock \
               moalgebry-theme-mac moalgebry-theme-fluent moalgebry-theme-win11; do
    if grep -qE "^$package " "$manifest"; then
        echo "PASS: $package is in the image"
    else
        echo "FAIL: $package is missing from the image"
        failures=$((failures + 1))
    fi
done
for package in snapd flatpak; do
    if grep -qE "^$package " "$manifest"; then
        echo "PASS: $package is in the image"
    else
        echo "FAIL: $package is missing from the image"
        failures=$((failures + 1))
    fi
done

mkdir -p test-results test-screenshots
if [[ $build_only == 1 ]]; then
    echo "build-only: $iso"
    echo "ISO_PATH=$iso" >> "${GITHUB_ENV:-/dev/null}"
    exit $failures
fi
if ! python3 ci/plain-boot.py "$iso" test-results/boot 2>&1 | tee test-results/boot.log; then
    failures=$((failures + 1))
fi
for frame in test-results/boot/*.png; do
    [[ -f $frame ]] && cp -- "$frame" test-screenshots/
done
# The serial console is the only place an early boot failure says anything,
# so it goes into the log even when no frame was produced.
if [[ -f test-results/boot/serial.log ]]; then
    printf '\n=== last 120 lines of the guest serial console ===\n'
    tail -n 120 test-results/boot/serial.log || true
fi
printf 'screenshots collected: %s\n' "$(find test-screenshots -name '*.png' | wc -l)"
[[ $failures == 0 ]]
