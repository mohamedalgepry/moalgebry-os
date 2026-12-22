#!/bin/bash

#==========================
# Set up the environment
#==========================
set -e                  # exit on error
set -o pipefail         # exit on pipeline error
set -u                  # treat unset variable as error
export HOME=/root
# These files are copied into the chroot immediately before this script runs.
# shellcheck disable=SC1091
source /root/mods/shared.sh
# Build inputs the workflow asked for. They are written here because a chroot does
# not inherit the caller's environment, and they are read before args.sh so the
# defaults in that file only apply when nothing was asked for.
if [ -f /root/moalgebry-build.env ]; then
    # shellcheck disable=SC1091
    . /root/moalgebry-build.env
fi
# shellcheck disable=SC1091
source /root/mods/args.sh

#==========================
# Variables for mods
#==========================
print_ok "Building variables for mods:"

echo "TARGET_UBUNTU_VERSION=$TARGET_UBUNTU_VERSION"
echo "APT_SOURCE=$APT_SOURCE"
echo "TARGET_NAME=$TARGET_NAME"
echo "TARGET_BUSINESS_NAME=$TARGET_BUSINESS_NAME"
echo "TARGET_BUILD_VERSION=$TARGET_BUILD_VERSION"
# What the image is being built as. These two decide the look and the colour
# scheme, and they were silently empty for every build so far.
echo "MOALGEBRY_LOOK=${MOALGEBRY_LOOK:-}"
echo "MOALGEBRY_COLOR_SCHEME=${MOALGEBRY_COLOR_SCHEME:-}"

#==========================
# Execute mods
#==========================
for mod in "$SCRIPT_DIR"/*; do
    if [[ -d "$mod" && -f "$mod/install.sh" ]]; then
        print_info "Processing mod: $mod"
        (
            cd "$mod" && \
            chmod +x install.sh && \
            bash "$mod/install.sh"
        )
    fi
done
