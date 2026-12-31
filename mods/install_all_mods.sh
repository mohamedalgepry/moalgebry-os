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
    # Exported, not only set: each mod runs as its own process, and a variable that
    # is set here but not exported is invisible there. A build asked for 1024x768 in
    # that file and the installed system still said 1920x1080 for exactly this reason.
    set -a
    # shellcheck disable=SC1091
    . /root/moalgebry-build.env
    set +a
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

# A control run: the shell extensions this project adds are left off, so the portal
# and the shell can be observed on an image that carries none of our additions to
# them. CI only; a shipped image never sets this.
case "${MOALGEBRY_CI_SKIP_EXTENSIONS:-0}" in
    ""|0) ;;
    *)
        print_warn "CONTROL RUN: shell extensions left off: ${MOALGEBRY_CI_SKIP_EXTENSIONS}"
        export MOALGEBRY_CI_SKIP_EXTENSIONS
        ;;
esac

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

#==========================
# Every package must be configured
#==========================
# A package left unconfigured is a system that ships half installed: its files are on
# disk and the postinst that makes them take effect never ran. That was a line in the
# log, and a line in the log is read by an eye, and an eye lets it pass - the build of
# 31 December printed "dpkg: error processing package moalgebry-shell-theme" and no
# run ever asked whether anything was left behind. The build stops on it now.
audit="$(dpkg --audit 2>&1 || true)"
if [[ -n "$audit" ]]; then
    print_error "packages left unconfigured after the mods:"
    printf '%s\n' "$audit"
    exit 1
fi
print_ok "every package is configured: dpkg --audit printed nothing"
