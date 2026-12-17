#!/bin/bash
# menuconfig.sh — TUI for editing the Moalgebry build configuration (args.sh)
set -euo pipefail

DIALOG=${DIALOG:-whiptail}
ARGS_FILE="$(dirname "$(readlink -f "$0")")/args.sh"
BACKUP_FILE=$(mktemp)
SAVE_CHANGES=false

cp -- "$ARGS_FILE" "$BACKUP_FILE"

cleanup() {
    if [ "$SAVE_CHANGES" != true ]; then
        cp -- "$BACKUP_FILE" "$ARGS_FILE"
    fi
    rm -f -- "$BACKUP_FILE"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# ---------------------------------------------------------------------------
# Helpers: get current value, set new value
# ---------------------------------------------------------------------------
get() {
    local key="$1"
    (
        # Evaluate computed defaults without leaking args.sh environment
        # changes (HOME, locale, etc.) into the menuconfig process.
        # shellcheck disable=SC1090
        source "$ARGS_FILE"
        printf '%s\n' "${!key}"
    )
}
set_val() {
    local key="$1" val="$2"
    # Escape forward slashes for sed
    local escaped
    escaped=$(printf '%s\n' "$val" | sed 's/[\/&]/\\&/g')
    sed -i "s|^export ${key}=.*|export ${key}=\"${escaped}\"|" "$ARGS_FILE"
}

# ---------------------------------------------------------------------------
# Dialog wrapper
# ---------------------------------------------------------------------------
inputbox() {
    local title="$1" text="$2" init="$3"
    local rc=0
    result=$($DIALOG --title "$title" --inputbox "$text" 10 60 "$init" 3>&1 1>&2 2>&3) || rc=$?
    return $rc
}
menubox() {
    local title="$1" text="$2"
    shift 2
    local rc=0
    result=$($DIALOG --title "$title" --menu "$text" 0 0 0 "$@" 3>&1 1>&2 2>&3) || rc=$?
    return $rc
}
msg() {
    $DIALOG --title "$1" --msgbox "$2" 0 0
}

# ---------------------------------------------------------------------------
# Sub-menus
# ---------------------------------------------------------------------------
edit_os() {
    while true; do
        result=""
        menubox "OS Information" "Select to edit:" \
            "codename"  "Ubuntu codename       [$(get TARGET_UBUNTU_VERSION)]" \
            "name"      "OS short name         [$(get TARGET_NAME)]" \
            "business"  "OS display name       [$(get TARGET_BUSINESS_NAME)]" \
            "version"   "Build version         [$(get TARGET_BUILD_VERSION)]" \
            "back"      "< Back"
        case "$result" in
            codename)
                inputbox "Ubuntu Codename" "Release codename (jammy/noble/oracular/plucky/questing/resolute):" "$(get TARGET_UBUNTU_VERSION)" || continue
                set_val TARGET_UBUNTU_VERSION "$result" ;;
            name)
                inputbox "OS Short Name" "Lowercase, no spaces/special chars:" "$(get TARGET_NAME)" || continue
                set_val TARGET_NAME "$result" ;;
            business)
                inputbox "OS Display Name" "Business name, no special chars:" "$(get TARGET_BUSINESS_NAME)" || continue
                set_val TARGET_BUSINESS_NAME "$result" ;;
            version)
                inputbox "Build Version" "Version string (e.g. 2.0.0, 2.0.0-beta1):" "$(get TARGET_BUILD_VERSION)" || continue
                set_val TARGET_BUILD_VERSION "$result" ;;
            back|"") return ;;
        esac
    done
}

edit_repos() {
    while true; do
        result=""
        menubox "Repositories" "Select to edit:" \
            "apt"       "Ubuntu mirror         [$(get APT_SOURCE)]" \
            "repo"      "Our archive           [$(get MOALGEBRY_REPO_URL)]" \
            "back"      "< Back"
        case "$result" in
            apt)
                inputbox "APT Mirror" "Ubuntu mirror URL:" "$(get APT_SOURCE)" || continue
                set_val APT_SOURCE "$result" ;;
            repo)
                # The image is built from the Ubuntu archive plus our own signed
                # archive. There is no third-party package server in this build:
                # the menu used to offer somebody else's, and it configured a
                # variable nothing reads.
                inputbox "Our archive" "Our repository URL (empty: Ubuntu only):" "$(get MOALGEBRY_REPO_URL)" || continue
                set_val MOALGEBRY_REPO_URL "$result" ;;
            back|"") return ;;
        esac
    done
}

edit_build() {
    while true; do
        result=""
        menubox "Build Options" "Select to edit:" \
            "arch" "Target architecture   [$(get TARGET_ARCH)]" \
            "back" "< Back"
        case "$result" in
            arch)
                local choice
                # amd64 only: an arm64 ISO, archive and install have never been
                # built or tested, so offering the choice would advertise support
                # that does not exist yet.
                $DIALOG --title "Target Architecture" --msgbox \
                    "amd64 (Intel / AMD 64-bit) is the only supported target.\n\narm64 is not offered until an ISO, an archive and an install have been built and tested on it." \
                    10 60 3>&1 1>&2 2>&3 || true
                ;;
            back|"") return ;;
        esac
    done
}

# ---------------------------------------------------------------------------
# Main loop
# ---------------------------------------------------------------------------
while true; do
    result=""
    menubox "Moalgebry Build Configuration" "make menuconfig — edit args.sh" \
        "os"        "OS Information" \
        "repos"     "Repositories" \
        "build"     "Build Options" \
        "save"      "Save & Exit" \
        "exit"      "Exit without saving"
    case "$result" in
        os)     edit_os ;;
        repos)  edit_repos ;;
        build)  edit_build ;;
        save)
            SAVE_CHANGES=true
            msg "Saved" "Configuration saved to args.sh.\nRun 'make' to build."
            exit 0 ;;
        exit|"")
            exit 0 ;;
    esac
done
