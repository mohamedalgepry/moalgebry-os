#!/bin/bash

#==========================
# Set up the environment
#==========================
set -e                  # exit on error
set -o pipefail         # exit on pipeline error
set -u                  # treat unset variable as error
SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
export SCRIPT_DIR

# What this build was asked for, said out loud in the log. A setting that never
# reaches the build is invisible otherwise.
echo "[BUILD] repository='${MOALGEBRY_REPO_URL:-}' ci-install='${MOALGEBRY_CI_INSTALL:-}' ci-showcase='${MOALGEBRY_CI_SHOWCASE:-}' ci-greeter='${MOALGEBRY_CI_GREETER:-}'"

source "$SCRIPT_DIR/shared.sh"
source "$SCRIPT_DIR/args.sh"

# Do NOT derive this label from TARGET_NAME. Rufus ISO mode replaces the old
# volume-label substring across matching boot command lines, not just CDLABEL
# values. With a label of just "moalgebry", FAT label uppercasing would also turn
# rd.moalgebry.live=1 into rd.MOALGEBRY.live=1. Our case-sensitive Live hooks then
# skip BOTH media verification and Live-user setup, leaving a GDM login prompt.
# That bare name is not sufficient either: a custom USB label would also rewrite
# MOALGEBRY-PERSIST. Keep the media label distinct from parameter names and the
# persistence label; changing the USB label must only change media references.
# Regression coverage: make test TEST_ARGS="--live-usb-only --no-tui".
LIVE_MEDIA_LABEL="MOALGEBRYOS"
# A FAT volume label holds 11 characters. A longer one is silently truncated by
# the tools that write the stick, and the boot line's CDLABEL then no longer
# matches the medium, so the Live system cannot find its own root.
if [[ ! "${LIVE_MEDIA_LABEL}" =~ ^[A-Z0-9_]{1,11}$ ]]; then
    echo "LIVE_MEDIA_LABEL '$LIVE_MEDIA_LABEL' is not a usable FAT volume label (A-Z, 0-9, _, at most 11)." >&2
    exit 1
fi

# Reject unsupported targets before starting either build workshop.
case "$TARGET_ARCH" in
    amd64) ;;
    arm64)
        echo "arm64 is not supported yet: no arm64 ISO, archive or install has been built and tested." >&2
        echo "The build code for it is still here; this refusal goes away when that work is done." >&2
        exit 2
        ;;
    *)
        print_error "Unsupported target architecture: $TARGET_ARCH"
        exit 1
        ;;
esac

function bind_signal() {
    print_ok "Bind signal..."
    trap umount_on_exit EXIT
    judge "Bind signal"
}

function clean() {
    print_ok "Cleaning up previous build..."
    sudo umount new_building_os/sys || sudo umount -lf new_building_os/sys || true
    sudo umount new_building_os/proc || sudo umount -lf new_building_os/proc || true
    sudo umount new_building_os/dev || sudo umount -lf new_building_os/dev || true
    sudo umount new_building_os/run || sudo umount -lf new_building_os/run || true
    sudo rm -rf new_building_os official_ubuntu_os image || true
    judge "Clean up build artifacts"
}

function prepare_iso_directory() {
    print_ok "Creating image directory..."
    sudo rm -rf image
    mkdir -p image/{LiveOS,isolinux,.disk}
    judge "Create image directory"
}

# Contract: prepare_iso_directory has created the shared image/ output tree.
# On success, this workshop has unmounted new_building_os and exported:
#   image/LiveOS/{rootfs.squashfs,vmlinuz,initrd,filesystem.manifest,filesystem.size}
#   image/boot/grub/fonts/moalgebry-unicode-16.pf2
#   image/boot/grub/themes/moalgebry-grub-theme/
# We require the completed system to provide its kernel symlink, the dedicated
# /boot/moalgebry-live-initrd.img and the packaged GRUB theme. Only this workshop
# knows those rootfs paths; build_iso consumes the exported files.
function run_chroot_moalgebry() {
    download_base_system
    mount_folders
    setup_apt
    apply_moalgebry_mods
    umount_folders
    prepare_live_grub_font
    prepare_live_grub_theme
    export_moalgebry_payload
}

function download_base_system() {
    # Early mods need dbus-uuidgen, which the base system's bus daemon provides.
    bootstrap_ubuntu_root "$SCRIPT_DIR/new_building_os" ca-certificates,wget,dbus-bin
}

# Shared bootstrap only; package sources and workshop actions remain explicit.
function bootstrap_ubuntu_root() {
    local target_root=$1
    local packages=$2
    print_ok "Bootstrapping Ubuntu $TARGET_UBUNTU_VERSION ($TARGET_ARCH) in $target_root..."
    sudo mkdir -p "$target_root"
    sudo debootstrap --arch="$TARGET_ARCH" --variant=minbase \
        --include="$packages" \
        "$TARGET_UBUNTU_VERSION" "$target_root" "$APT_SOURCE"
    judge "Bootstrap Ubuntu build environment"
}

function configure_ubuntu_sources() {
    local target_root=$1
    print_ok "Setting up Ubuntu apt sources in chroot..."
    sudo mkdir -p "$target_root/etc/apt/sources.list.d"
    sudo tee "$target_root/etc/apt/sources.list.d/ubuntu.sources" > /dev/null <<EOF
Types: deb
URIs: $APT_SOURCE
Suites: $TARGET_UBUNTU_VERSION
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: $APT_SOURCE
Suites: $TARGET_UBUNTU_VERSION-updates
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: $APT_SOURCE
Suites: $TARGET_UBUNTU_VERSION-backports
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: $APT_SOURCE
Suites: $TARGET_UBUNTU_VERSION-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF
    judge "Set up Ubuntu apt sources"

    # Remove stale legacy-format sources.list (debootstrap artifact).
    # Ubuntu 24.04+ uses deb822 .sources files in sources.list.d/ instead.
    sudo rm -f "$target_root/etc/apt/sources.list"
}

function mount_folders() {
    print_ok "Reloading systemd daemon..."
    sudo systemctl daemon-reload
    judge "Reload systemd daemon"

    print_ok "Mounting /dev /run from host to build dir..."
    sudo mount --bind /dev new_building_os/dev
    sudo mount --bind /run new_building_os/run
    judge "Mount /dev /run"

    if [ ! -d new_building_os/run/systemd/system ]; then
        print_error "Chroot /run/systemd/system is missing; build on a systemd-booted host so APKG AutoEnable units are enabled."
        exit 1
    fi

    print_ok "Mounting /proc /sys /dev/pts within chroot..."
    sudo chroot new_building_os mount none -t proc /proc
    sudo chroot new_building_os mount none -t sysfs /sys
    sudo chroot new_building_os mount none -t devpts /dev/pts
    judge "Mount /proc /sys /dev/pts"

    print_ok "Copying mods to chroot /root/mods..."
    sudo cp -r "$SCRIPT_DIR/mods" new_building_os/root/mods
    sudo cp "$SCRIPT_DIR/args.sh" new_building_os/root/mods/args.sh
    sudo cp "$SCRIPT_DIR/shared.sh" new_building_os/root/mods/shared.sh
    # Our own packages live once, in packages/, and the mods install from there
    # rather than from a second copy inside the mod directory.
    if [ -d "$SCRIPT_DIR/packages" ]; then
        sudo cp -r "$SCRIPT_DIR/packages" new_building_os/root/packages
    fi
    # The archive keyring travels with the image, from the same tree.
    if [ -d "$SCRIPT_DIR/archive" ]; then
        sudo cp -r "$SCRIPT_DIR/archive" new_building_os/root/archive
    fi
    # A chroot does not inherit this shell's environment, so the repository
    # settings are written where mod 88 can read them.
    printf 'MOALGEBRY_REPO_URL=%s\nMOALGEBRY_REPO_SUITE=%s\n' \
        "${MOALGEBRY_REPO_URL:-}" "${MOALGEBRY_REPO_SUITE:-stable}" \
        > /tmp/moalgebry-repo.env
    sudo cp /tmp/moalgebry-repo.env new_building_os/root/moalgebry-repo.env
    # The install test needs an installer that asks nothing. It is staged only
    # when the builder asks for it, so a shipped image never carries it.
    # The session language travels too: the locale mod writes /etc/default/locale
    # from it, and without it here a build asked for in Arabic shipped an English
    # desktop while its own program was in Arabic.
    # A control run asks for the image without the shell extensions this project
    # adds, so a defect in the portal or in the shell can be told apart from the
    # Ubuntu base it sits on. It travels like every other build input, and a shipped
    # image never sees it.
    printf 'MOALGEBRY_CI_INSTALL=%s\nMOALGEBRY_CI_SHOWCASE=%s\nMOALGEBRY_CI_GREETER=%s\nMOALGEBRY_STARTMENU=%s\nMOALGEBRY_CI_KEEP_KDUMP=%s\nMOALGEBRY_CI_SETTINGS=%s\nMOALGEBRY_CI_LANGUAGE=%s\nMOALGEBRY_CI_SKIP_EXTENSIONS=%s\nMOALGEBRY_CI_STOCK_ARCMENU=%s\nMOALGEBRY_CI_NO_ARCMENU_HOTKEY=%s\nMOALGEBRY_CI_PORTAL_PROBE=%s\nMOALGEBRY_CI_THEME_LIVE=%s\nMOALGEBRY_CI_PENDING_CHECK=%s\nMOALGEBRY_CI_WINDOW_CHECK=%s\nMOALGEBRY_CI_SETTINGS_ONLY=%s\nMOALGEBRY_CI_SETTINGS_TIMING=%s\n' \
        "${MOALGEBRY_CI_INSTALL:-0}" "${MOALGEBRY_CI_SHOWCASE:-0}" \
        "${MOALGEBRY_CI_GREETER:-0}" "${MOALGEBRY_STARTMENU:-1}" "${MOALGEBRY_CI_KEEP_KDUMP:-0}" \
        "${MOALGEBRY_CI_SETTINGS:-0}" "${MOALGEBRY_CI_LANGUAGE:-}" "${MOALGEBRY_CI_SKIP_EXTENSIONS:-0}" \
        "${MOALGEBRY_CI_STOCK_ARCMENU:-0}" "${MOALGEBRY_CI_NO_ARCMENU_HOTKEY:-0}" \
        "${MOALGEBRY_CI_PORTAL_PROBE:-0}" "${MOALGEBRY_CI_THEME_LIVE:-0}" \
        "${MOALGEBRY_CI_PENDING_CHECK:-0}" "${MOALGEBRY_CI_WINDOW_CHECK:-0}" \
        "${MOALGEBRY_CI_SETTINGS_ONLY:-0}" "${MOALGEBRY_CI_SETTINGS_TIMING:-0}" \
        > /tmp/moalgebry-ci.env
    sudo cp /tmp/moalgebry-ci.env new_building_os/root/moalgebry-ci.env
    # The settings run installs a real AppImage, and the installed machine has no
    # network to fetch one: it travels inside the image, in a path the test knows.
    # Staged only when the builder asks for that run, so a shipped ISO is without it.
    if [ "${MOALGEBRY_CI_SETTINGS:-0}" = 1 ]; then
        if [ -z "${MOALGEBRY_CI_APPIMAGE:-}" ] || [ ! -f "${MOALGEBRY_CI_APPIMAGE}" ]; then
            print_error "the settings run was asked for without an AppImage to install"
            exit 1
        fi
        appimage_name=$(basename "${MOALGEBRY_CI_APPIMAGE}")
        sudo install -Dm755 "${MOALGEBRY_CI_APPIMAGE}" \
            "new_building_os/usr/share/moalgebry/ci/${appimage_name}"
        print_ok "staged ${appimage_name} for the AppImage install test"
        printf 'MOALGEBRY_CI_APPIMAGE_NAME=%s\n' "${appimage_name}" \
            > /tmp/moalgebry-ci-appimage.env
        sudo cp /tmp/moalgebry-ci-appimage.env new_building_os/root/moalgebry-ci-appimage.env
    fi
    # The look and the colour scheme are build inputs, and a chroot does not
    # inherit this shell either: without this file a light build or the Mac-shaped
    # look was asked for and silently not built.
    printf 'MOALGEBRY_COLOR_SCHEME=%s\nMOALGEBRY_LOOK=%s\nMOALGEBRY_CI_LANGUAGE=%s\nMOALGEBRY_CI_GFXMODE=%s\n' \
        "${MOALGEBRY_COLOR_SCHEME:-prefer-dark}" "${MOALGEBRY_LOOK:-}" "${MOALGEBRY_CI_LANGUAGE:-}" "${MOALGEBRY_CI_GFXMODE:-}" \
        > /tmp/moalgebry-build.env
    sudo cp /tmp/moalgebry-build.env new_building_os/root/moalgebry-build.env
    # Said out loud, because an empty value here looked exactly like a build that
    # honoured the request.
    echo "--- build inputs: colour scheme '${MOALGEBRY_COLOR_SCHEME:-}' look '${MOALGEBRY_LOOK:-}'"
    if [ "${MOALGEBRY_CI_INSTALL:-0}" = 1 ] && [ -d "$SCRIPT_DIR/ci/calamares-ci" ]; then
        sudo cp -r "$SCRIPT_DIR/ci/calamares-ci" new_building_os/root/calamares-ci
    fi
}

function setup_apt() {
    configure_ubuntu_sources "$SCRIPT_DIR/new_building_os"

    # Plain Ubuntu base: no vendor apt source, no vendor keyring. Everything
    # in this image comes from the Ubuntu archive configured above.

    print_ok "Enabling apt recommends in chroot..."
    echo 'APT::Install-Recommends "true";' | sudo tee new_building_os/etc/apt/apt.conf.d/99-enable-recommends > /dev/null
    judge "Enable apt recommends"

    print_ok "Running apt update in chroot..."
    sudo chroot new_building_os apt update
    judge "Apt update in chroot"

    # Upgrade base system BEFORE mods run.  Swap packages (mod 01)
    # must not be visible to this upgrade — apt would try to
    # "normalize" them back to Ubuntu's lower version and fail.
    print_ok "Upgrading base system packages..."
    sudo chroot new_building_os apt -y upgrade
    judge "Upgrade base system"
}

function apply_moalgebry_mods() {
    print_ok "Running install_all_mods.sh in new_building_os..."
    print_warn "============================================"
    print_warn "   The following will run in chroot ENV!"
    print_warn "============================================"
    # The mods run inside a chroot, which does not inherit this environment, so
    # the settings that decide what the image is built with are passed on the
    # command line as well as written to a file. Belt and braces on purpose: the
    # file alone was empty for every build so far and nothing said so.
    sudo chroot new_building_os /usr/bin/env \
        DEBIAN_FRONTEND="${DEBIAN_FRONTEND:-readline}" \
        MOALGEBRY_REPO_URL="${MOALGEBRY_REPO_URL:-}" \
        MOALGEBRY_REPO_SUITE="${MOALGEBRY_REPO_SUITE:-stable}" \
        MOALGEBRY_CI_INSTALL="${MOALGEBRY_CI_INSTALL:-0}" \
        MOALGEBRY_CI_SHOWCASE="${MOALGEBRY_CI_SHOWCASE:-0}" \
        MOALGEBRY_CI_GREETER="${MOALGEBRY_CI_GREETER:-0}" \
        MOALGEBRY_CI_SKIP_EXTENSIONS="${MOALGEBRY_CI_SKIP_EXTENSIONS:-0}" \
        MOALGEBRY_CI_STOCK_ARCMENU="${MOALGEBRY_CI_STOCK_ARCMENU:-0}" \
        MOALGEBRY_CI_NO_ARCMENU_HOTKEY="${MOALGEBRY_CI_NO_ARCMENU_HOTKEY:-0}" \
        MOALGEBRY_CI_PORTAL_PROBE="${MOALGEBRY_CI_PORTAL_PROBE:-0}" \
        MOALGEBRY_CI_THEME_LIVE="${MOALGEBRY_CI_THEME_LIVE:-0}" \
        /root/mods/install_all_mods.sh -
    print_warn "============================================"
    print_warn "   chroot ENV execution completed!"
    print_warn "============================================"
    judge "Run install_all_mods.sh in new_building_os"

    print_ok "Sleeping for 5 seconds to allow chroot to exit cleanly..."
    sleep 5
}

function umount_folders() {
    print_ok "Cleaning mods from chroot /root/mods..."
    sudo rm -rf new_building_os/root/mods
    judge "Clean up chroot /root/mods"

    print_ok "Unmounting /proc /sys /dev/pts within chroot..."
    sudo chroot new_building_os umount /dev/pts || sudo chroot new_building_os umount -lf /dev/pts
    sudo chroot new_building_os umount /sys || sudo chroot new_building_os umount -lf /sys
    sudo chroot new_building_os umount /proc || sudo chroot new_building_os umount -lf /proc
    judge "Unmount /proc /sys /dev/pts"

    print_ok "Unmounting /dev /run outside of chroot..."
    sudo umount new_building_os/dev || sudo umount -lf new_building_os/dev
    sudo umount new_building_os/run || sudo umount -lf new_building_os/run
    judge "Unmount /dev /run"
}

function prepare_live_grub_font() {
    print_ok "Generating BIOS Unicode font for the Live ISO..."
    mkdir -p \
        image/isolinux \
        image/boot/grub/fonts
    grub-mkfont \
        --size="16" \
        --output="image/isolinux/moalgebry-unicode-16.pf2" \
        "/usr/share/fonts/opentype/unifont/unifont.otf"
    cp "image/isolinux/moalgebry-unicode-16.pf2" \
        "image/boot/grub/fonts/moalgebry-unicode-16.pf2"
    judge "Prepare readable Live GRUB font"
}

function prepare_live_grub_theme() {
    local source_dir="new_building_os/usr/share/grub/themes/moalgebry-grub-theme"
    # The theme is a design deliverable that does not exist yet. Until it does,
    # the Live ISO uses GRUB's own menu: that is a missing feature, not a broken
    # image, so it must not fail the build.
    if [ ! -d "$source_dir" ]; then
        print_warn "No GRUB theme installed; the Live menu will use GRUB defaults."
        return 0
    fi
    if [ ! -s "$source_dir/theme.txt" ] || [ ! -s "$source_dir/background.png" ] || [ ! -s "$source_dir/live-grub.cfg" ]; then
        print_error "Installed GRUB theme package is incomplete: $source_dir"
        exit 1
    fi
    mkdir -p image/boot/grub/themes
    cp -r "$source_dir" image/boot/grub/themes/
    judge "Copy packaged GRUB theme to Live ISO"
}

function export_moalgebry_payload() {
    local REAL_VMLINUZ REAL_INITRD filesystem_size
    # Copy the kernel and the separately-built non-host-only Live initrd.
    print_ok "Copying the Dracut Live boot artifacts to /LiveOS..."
    # Resolve the distro-maintained symlinks — they always point to the
    # current kernel, so we never pick a stale one left behind by apt.
    REAL_VMLINUZ=$(readlink -f new_building_os/vmlinuz 2>/dev/null)
    [ -f "$REAL_VMLINUZ" ] || REAL_VMLINUZ=$(readlink -f new_building_os/boot/vmlinuz 2>/dev/null)
    REAL_INITRD="new_building_os/boot/moalgebry-live-initrd.img"
    sudo cp "$REAL_VMLINUZ" image/LiveOS/vmlinuz
    sudo cp "$REAL_INITRD" image/LiveOS/initrd
    judge "Copy kernel files"

    # generate manifest
    print_ok "Generating manifest for filesystem..."
    sudo chroot new_building_os dpkg-query -W --showformat='${Package} ${Version}\n' | sudo tee image/LiveOS/filesystem.manifest >/dev/null 2>&1
    judge "Generate manifest for filesystem"
    judge "Generate manifest for filesystem-desktop"

    print_ok "Compressing the single root filesystem as /LiveOS/rootfs.squashfs..."
    # Keep SquashFS + ZSTD level 19 + 1 MiB blocks (benchmarked 2026-12):
    # - EROFS (ZSTD / LZMA / LZ4HC) was evaluated on the same frozen rootfs and
    #   rejected: slower builds, worse installer extraction, experimental tooling
    #   issues, and high migration cost across Dracut/installer/recovery components.
    # - Smaller SquashFS block sizes (512K / 256K / 128K) improved synthetic 4 KiB
    #   sparse random-read microbenchmarks, but 183 full Live ISO VM tests (NVMe +
    #   throttled USB 3.0/2.0 profiles + full UEFI/SB install) showed no real-world
    #   desktop boot (<1% delta) or install speedup: real Live boot densely reads
    #   ~550-620 MiB with kernel readahead, while smaller blocks inflate the ISO by
    #   +34-73 MiB (+1.5-3.2%), slow USB media-check (+0.9-3.0 s), and increase
    #   boot block I/O operations by +15-44%.
    sudo mksquashfs new_building_os image/LiveOS/rootfs.squashfs \
        -noappend -no-duplicates -no-recovery \
        -wildcards -b 1M \
        -comp zstd -Xcompression-level 19 \
        -e "var/cache/apt/archives/*" \
        -e "tmp/*" \
        -e "tmp/.*" \
        -e "boot/moalgebry-live-initrd.img" \
        -e "swapfile"
    judge "Compress rootfs"

    print_ok "Generating filesystem.size on /LiveOS/filesystem.size..."
    filesystem_size=$(sudo du -sx --block-size=1 new_building_os | cut -f1)
    printf '%s\n' "$filesystem_size" > image/LiveOS/filesystem.size
    judge "Generate filesystem.size"
}

# Contract: the configured Ubuntu suite/architecture must provide signed shim,
# CD GRUB and MokManager. On success, image/isolinux/live-efi/ contains:
#   amd64: BOOTX64.EFI, grubx64.efi, mmx64.efi
#   arm64: BOOTAA64.EFI, grubaa64.efi, mmaa64.efi
# build_iso copies these files into efiboot.img and removes the staging folder.
# official_ubuntu_os uses only Ubuntu sources; boot packages are downloaded and
# extracted, not installed. Neither this root nor its APT cache enters the ISO
# or our own squashfs. No Moalgebry rootfs contents are required here.
function run_chroot_ubuntu() {
    local target_root="$SCRIPT_DIR/official_ubuntu_os"
    bootstrap_ubuntu_root "$target_root" ca-certificates
    configure_ubuntu_sources "$target_root"
    sudo chroot "$target_root" apt-get update
    download_live_efi \
        "$target_root" "$SCRIPT_DIR/image/isolinux/live-efi" \
        "$TARGET_ARCH"
    judge "Export official Ubuntu Live bootloaders"
}

function download_live_efi() (
    set -euo pipefail
    target_root=$(realpath "$1")
    output=$(realpath -m "$2")
    target_arch=$3
    case "$target_arch" in
        amd64) efi_suffix=x64; grub_platform=x86_64 ;;
        arm64) efi_suffix=aa64; grub_platform=arm64 ;;
        *) echo "Unsupported Live EFI architecture: $target_arch" >&2; exit 1 ;;
    esac
    scratch=$(mktemp -d "$target_root/tmp/moalgebry-live-efi.XXXXXX")
    trap 'rm -rf -- "$scratch"' EXIT

    # Use only target Ubuntu sources, as the build user rather than root.
    sudo --preserve-env=HOME chroot --userspec="$(id -u):$(id -g)" "$target_root" /bin/sh -ec '
        cd "$1"
        apt-get -o Dir::Etc::sourcelist=/etc/apt/sources.list.d/ubuntu.sources \
            -o Dir::Etc::sourceparts=- download \
            "grub-efi-$2-signed:$2" "shim-signed:$2"
    ' sh "/${scratch#"${target_root%/}/"}" "$target_arch"

    for deb in "$scratch"/*.deb; do
        dpkg-deb --extract "$deb" "$scratch/payload"
    done
    mkdir -p "$output"
    install -m 0644 "$scratch/payload/usr/lib/grub/$grub_platform-efi-signed/gcd$efi_suffix.efi.signed" "$output/grub$efi_suffix.efi"
    install -m 0644 "$scratch/payload/usr/lib/shim/shim$efi_suffix.efi.signed.latest" "$output/BOOT${efi_suffix^^}.EFI"
    install -m 0644 "$scratch/payload/usr/lib/shim/mm$efi_suffix.efi" "$output/mm$efi_suffix.efi"
)

function generate_live_grub_config() {
    local try_text="Try or Install $TARGET_BUSINESS_NAME"
    local togo_text="$TARGET_BUSINESS_NAME To Go (Persistent on USB)"
    # Our Live checker owns media verification; do not enable rd.live.check.
    local live_boot_args="root=live:CDLABEL=$LIVE_MEDIA_LABEL rd.live.dir=LiveOS rd.live.squashimg=rootfs.squashfs rd.overlay rd.moalgebry.live=1 console=ttyS0,115200"
    local verified_boot_args="$live_boot_args rd.moalgebry.media-check=1"
    local regional_entries=""
    local region_count=0
    local test_entry=""
    local code label timezone keyboard extra

    # The Live region is only a boot-time default; it does not constrain the installer.
    while IFS='|' read -r code label timezone keyboard extra; do
        [[ -n $code ]] || continue
        if [[ -z $label || -z $timezone || -z $keyboard || -n $extra ]]; then
            printf 'Invalid Live regional policy entry: %s\n' "$code" >&2
            return 1
        fi
        case "$code:$timezone:$keyboard" in
            *[!A-Za-z0-9_+./:@-]*)
                printf 'Unsafe Live regional policy entry: %s\n' "$code" >&2
                return 1
                ;;
        esac
        case "$label" in
            *\"*|*\\*|*\$*)
                printf 'Unsafe Live GRUB label: %s\n' "$label" >&2
                return 1
                ;;
        esac
        region_count=$((region_count + 1))
        regional_entries="$regional_entries
    menuentry \"$label\" --class lang {
        set gfxpayload=auto
        linux   /LiveOS/vmlinuz $verified_boot_args locale=$code.UTF-8 timezone=$timezone systemd.timezone=$timezone rd.moalgebry.keyboard=$keyboard quiet splash ---
        initrd  /LiveOS/initrd
    }"
    done <<< "$SUPPORTED_LIVE_REGIONS"
    if ((region_count != 30)); then
        printf 'Live regional policy must contain exactly 30 entries\n' >&2
        return 1
    fi

    # Test-only: an image built for a test in a named language boots into it, so the
    # installer's own screens can be photographed in that language instead of being
    # described. Nothing is added when the variable is unset, and the real menu is
    # untouched.
    if [ -n "${MOALGEBRY_CI_LANGUAGE:-}" ]; then
        test_entry="    menuentry \"Try or Install $TARGET_BUSINESS_NAME ($MOALGEBRY_CI_LANGUAGE)\" --class moalgebry {
        set gfxpayload=auto
        linux   /LiveOS/vmlinuz $verified_boot_args locale=$MOALGEBRY_CI_LANGUAGE systemd.setenv=LANG=$MOALGEBRY_CI_LANGUAGE systemd.setenv=LC_ALL=$MOALGEBRY_CI_LANGUAGE timezone=Africa/Cairo systemd.timezone=Africa/Cairo rd.moalgebry.keyboard=us quiet splash ---
        initrd  /LiveOS/initrd
    }"
    fi

    cat <<EOF
search --set=root --file /$TARGET_NAME

# BIOS firmware can pick 640x480 for "auto" even when larger VBE modes work.
# Prefer a readable menu there, but retain auto for older BIOS implementations.
# UEFI keeps the same automatic policy as an installed Moalgebry system.
if [ "\$grub_platform" = "pc" ]; then
    set gfxmode=1024x768,800x600,auto
else
    set gfxmode=auto
fi
if [ "\$grub_platform" = "efi" ]; then
    insmod efi_gop
else
    insmod all_video
fi
insmod gfxterm
insmod font
set theme_font_ready=0
if loadfont unicode ; then
    set theme_font_ready=1
    terminal_output gfxterm
elif loadfont /boot/grub/fonts/moalgebry-unicode-16.pf2 ; then
    set theme_font_ready=1
    terminal_output gfxterm
elif loadfont /isolinux/moalgebry-unicode-16.pf2 ; then
    set theme_font_ready=1
    terminal_output gfxterm
fi
if [ -f /boot/grub/themes/moalgebry-grub-theme/live-grub.cfg ]; then
    source /boot/grub/themes/moalgebry-grub-theme/live-grub.cfg
fi

set default="0"
set timeout=10

$test_entry
submenu "$try_text" --class moalgebry {
$regional_entries
}

submenu "Advanced Options..." --class recovery {
    menuentry "$try_text (Safe Graphics)" --class driver {
        set gfxpayload=auto
        linux   /LiveOS/vmlinuz $verified_boot_args nomodeset ---
        initrd  /LiveOS/initrd
    }
    menuentry "$try_text (Console Compatibility)" --class recovery {
        set gfxpayload=auto
        linux   /LiveOS/vmlinuz $verified_boot_args quiet splash console=tty0 ---
        initrd  /LiveOS/initrd
    }
    menuentry "$try_text (Skip Media Check)" --class recovery {
        set gfxpayload=auto
        linux   /LiveOS/vmlinuz $live_boot_args quiet splash ---
        initrd  /LiveOS/initrd
    }
    menuentry "$togo_text" --class moalgebry {
        # Optical media cannot hold a writable persistence partition.
        insmod regexp
        if regexp '^cd[0-9]+$' "\$root"; then
            clear
            echo 'Moalgebry To Go requires a USB drive written in DD mode with unallocated space after the image.'
            echo 'This boot medium is not supported. Powering off in 15 seconds.'
            sleep 15
            insmod halt
            halt
        fi
        set gfxpayload=auto
        linux   /LiveOS/vmlinuz root=live:CDLABEL=$LIVE_MEDIA_LABEL rd.live.dir=LiveOS rd.live.squashimg=rootfs.squashfs rd.overlay=LABEL=MOALGEBRY-PERSIST rd.live.overlay.cowfs=ext4 rd.moalgebry.live=1 rd.moalgebry.media-check=1 quiet splash ---
        initrd  /LiveOS/initrd
    }
}

if [ "\$grub_platform" == "efi" ]; then
    menuentry "Boot from next volume" --class find.efi {
        exit 1
    }
    menuentry "UEFI Firmware Settings" --class efi {
        fwsetup
    }
fi
EOF
}

# Assemble the removable-media entry without requiring a local MOK or network.
function prepare_live_efi() (
    set -euo pipefail
    image=$(realpath "$1")
    loaders=$(realpath "$2")
    media_label=$3
    scratch=$(mktemp -d)
    trap 'rm -rf -- "$scratch"' EXIT
    printf 'search --no-floppy --label --set=moalgebry_iso %s\nset prefix=($moalgebry_iso)/boot/grub\nconfigfile $prefix/grub.cfg\n' \
        "$media_label" > "$scratch/grub.cfg"
    mmd -i "$image" ::/EFI ::/EFI/BOOT
    mcopy -i "$image" "$loaders"/* ::/EFI/BOOT/
    mcopy -i "$image" "$scratch/grub.cfg" ::/EFI/BOOT/grub.cfg
)

function build_iso() {
    print_ok "Building ISO image..."

    print_ok "Generating grub.cfg..."
    touch "image/$TARGET_NAME"
    cp "$SCRIPT_DIR/args.sh" "image/$TARGET_NAME"
    judge "Copy build args to disk"

    generate_live_grub_config > image/isolinux/grub.cfg
    judge "Generate grub.cfg"


    print_ok "Generating README.diskdefines..."
    cat << EOF > image/README.diskdefines
#define DISKNAME  Try $TARGET_BUSINESS_NAME
#define TYPE  binary
#define TYPEbinary  1
#define ARCH  $TARGET_ARCH
#define ARCH${TARGET_ARCH}  1
#define DISKNUM  1
#define DISKNUM1  1
#define TOTALNUM  0
#define TOTALNUM0  1
EOF
    judge "Generate README.diskdefines"

    DATE=$(TZ="UTC" date +"%y%m%d%H%M")
    cat << EOF > image/README.md
# $TARGET_BUSINESS_NAME $TARGET_BUILD_VERSION

$TARGET_BUSINESS_NAME is a custom Ubuntu-based Linux distribution that offers a familiar and easy-to-use experience for anyone moving to Linux.

This image is built with the following configurations:

- **Version**: $TARGET_BUILD_VERSION
- **Date**: $DATE

## Licensing and source code

$TARGET_BUSINESS_NAME includes components under different licenses. Our [ISO build scripts](https://github.com/mohamedalgepry/moalgebry-os) are licensed under GPLv3, except where otherwise stated. Other components retain their respective licenses; including them in this image does not place the entire operating system under GPLv3. This image is built on Ubuntu and on the AnduinOS 2 build system, and the notices in OSS.md record both.

The [package manifest](LiveOS/filesystem.manifest) is generated automatically from this image and lists its installed package names and versions.

After booting the live system or installing it, consult \`/usr/share/doc/<package>/copyright\` for each package's copyright and license notices, and \`/usr/share/common-licenses/\` for common license texts.

Our package sources and build recipes are in the same public repository, [moalgebry-os](https://github.com/mohamedalgepry/moalgebry-os). OSS.md there records what this image ships, under which licence, and where the corresponding source is.

## Privacy

The image carries no telemetry of ours and no account of ours to report to: nothing in it sends anything about you or your machine to us. Software from other projects behaves as those projects document, and you can read their notices in \`/usr/share/doc\`.

## Please verify the checksum!!!

To verify the integrity of the image, you can calculate the md5sum of the image and compare it with the value in the file \`md5sum.txt\`.

To do this, run the following command in the terminal:

\`\`\`bash
md5sum -c md5sum.txt | grep -v 'OK'
\`\`\`

No output indicates that the image is correct.

## How to use

Press F12 to enter the boot menu when you start your computer. Select the USB drive to boot from.

## More information

For how the image is built and what is in it, see the [moalgebry-os repository](https://github.com/mohamedalgepry/moalgebry-os).
EOF

    pushd image
    print_ok "Creating EFI boot image on /isolinux/efiboot.img..."
    (
        cd isolinux
        dd if=/dev/zero of=efiboot.img bs=1M count=10
        mkfs.vfat efiboot.img

        prepare_live_efi efiboot.img live-efi "$LIVE_MEDIA_LABEL"
        # These are build inputs, not extra files in the finished ISO.
        find live-efi -maxdepth 1 -type f -delete
        rmdir live-efi
    )
    judge "Create EFI boot image"

    # BIOS boot image — amd64-only.  ARM64 machines are pure UEFI.
    if [ "$TARGET_ARCH" = "amd64" ]; then
        print_ok "Creating BIOS boot image on /isolinux/bios.img..."
        grub-mkstandalone \
            --format=i386-pc \
            --output=isolinux/core.img \
            --install-modules="linux16 linux normal iso9660 biosdisk memdisk search tar ls font gfxterm gfxmenu png all_video configfile test regexp halt" \
            --modules="linux16 linux normal iso9660 biosdisk search font gfxterm gfxmenu png all_video configfile test regexp halt" \
            --locales="" \
            --fonts="" \
            "boot/grub/grub.cfg=isolinux/grub.cfg"
        judge "Create BIOS boot image"

        print_ok "Creating hybrid boot image on /isolinux/bios.img..."
        cat /usr/lib/grub/i386-pc/cdboot.img isolinux/core.img > isolinux/bios.img
        judge "Create hybrid boot image"
    fi

    print_ok "Creating .disk/info..."
    echo "$TARGET_BUSINESS_NAME $TARGET_BUILD_VERSION $TARGET_UBUNTU_VERSION - Release $TARGET_ARCH ($(date +%Y%m%d))" | sudo tee .disk/info
    judge "Create .disk/info"

    print_ok "Creating md5sum.txt..."
    # ISO-mode writers legitimately rewrite this config's volume references.
    # Hashing it here would falsely report corruption after a custom-label
    # rewrite, even with the namespace collision above fixed. Exclude only this
    # mutable config, not all .cfg files or any system payload. Kernel, initrd,
    # SquashFS and package manifest remain checked; whole-ISO/DD checks still
    # cover this config as well. This exception does not fix mangled boot keys:
    # media verification cannot run if rd.moalgebry.live itself was rewritten.
    sudo /bin/bash -c 'find . -type f ! -name md5sum.txt ! -name bios.img ! -name efiboot.img ! -path ./isolinux/grub.cfg -print0 | xargs -0 md5sum > md5sum.txt'
    judge "Create md5sum.txt"

    print_ok "Creating iso image on $SCRIPT_DIR/$TARGET_NAME.iso (arch: $TARGET_ARCH)..."
    if [ "$TARGET_ARCH" = "amd64" ]; then
        # amd64: hybrid ISO with BIOS (El Torito) + UEFI
        sudo xorriso \
            -as mkisofs \
            -r -J \
            -iso-level 3 \
            -full-iso9660-filenames \
            -volid "$LIVE_MEDIA_LABEL" \
            -partition_offset 16 \
            -eltorito-boot boot/grub/bios.img \
                -no-emul-boot \
                -boot-load-size 4 \
                -boot-info-table \
                --eltorito-catalog boot/grub/boot.cat \
                --grub2-boot-info \
                --grub2-mbr /usr/lib/grub/i386-pc/boot_hybrid.img \
            -eltorito-alt-boot \
                -e EFI/efiboot.img \
                -no-emul-boot \
                -append_partition 2 0xef isolinux/efiboot.img \
            -output "$SCRIPT_DIR/$TARGET_NAME.iso" \
            -m "isolinux/efiboot.img" \
            -m "isolinux/bios.img" \
            -graft-points \
                "/EFI/efiboot.img=isolinux/efiboot.img" \
                "/boot/grub/grub.cfg=isolinux/grub.cfg" \
                "/boot/grub/bios.img=isolinux/bios.img" \
                "."
    else
        # arm64: UEFI-only ISO — no BIOS, no El Torito, no hybrid MBR
        sudo xorriso \
            -as mkisofs \
            -r -J \
            -iso-level 3 \
            -full-iso9660-filenames \
            -volid "$LIVE_MEDIA_LABEL" \
            -partition_offset 16 \
            -e EFI/efiboot.img \
            -no-emul-boot \
            -append_partition 2 0xef isolinux/efiboot.img \
            -appended_part_as_gpt \
            -output "$SCRIPT_DIR/$TARGET_NAME.iso" \
            -m "isolinux/efiboot.img" \
            -graft-points \
                "/EFI/efiboot.img=isolinux/efiboot.img" \
                "/boot/grub/grub.cfg=isolinux/grub.cfg" \
                "."
    fi

    judge "Create iso image"

    print_ok "Embedding the Dracut rd.live.check media checksum..."
    sudo implantisomd5 --force "$SCRIPT_DIR/$TARGET_NAME.iso"
    judge "Embed ISO media checksum"

    print_ok "Moving iso image to $SCRIPT_DIR/dist/$TARGET_BUSINESS_NAME-$TARGET_BUILD_VERSION-$DATE.iso..."
    mkdir -p "$SCRIPT_DIR/dist"
    mv "$SCRIPT_DIR/$TARGET_NAME.iso" "$SCRIPT_DIR/dist/$TARGET_BUSINESS_NAME-$TARGET_BUILD_VERSION-$DATE-$TARGET_ARCH.iso"
    judge "Move iso image"

    print_ok "Generating sha256 checksum..."
    HASH=$(sha256sum "$SCRIPT_DIR/dist/$TARGET_BUSINESS_NAME-$TARGET_BUILD_VERSION-$DATE-$TARGET_ARCH.iso" | cut -d ' ' -f 1)
    echo "SHA256: $HASH" > "$SCRIPT_DIR/dist/$TARGET_BUSINESS_NAME-$TARGET_BUILD_VERSION-$DATE-$TARGET_ARCH.sha256"
    judge "Generate sha256 checksum"

    popd
}

function umount_on_exit() {
    sleep 2
    print_ok "Unmounting filesystems before exit..."
    sudo umount "$SCRIPT_DIR/new_building_os/sys" || sudo umount -lf "$SCRIPT_DIR/new_building_os/sys" || true
    sudo umount "$SCRIPT_DIR/new_building_os/proc" || sudo umount -lf "$SCRIPT_DIR/new_building_os/proc" || true
    sudo umount "$SCRIPT_DIR/new_building_os/dev" || sudo umount -lf "$SCRIPT_DIR/new_building_os/dev" || true
    sudo umount "$SCRIPT_DIR/new_building_os/run" || sudo umount -lf "$SCRIPT_DIR/new_building_os/run" || true
    judge "Unmount filesystems before exit"
}

# Business call tree (in execution order; shell commands and logging omitted):
# main
# ├── bind_signal
# │   └── umount_on_exit [registered EXIT callback, runs on exit]
# ├── clean
# ├── prepare_iso_directory
# ├── run_chroot_moalgebry -> image/LiveOS payload + GRUB font/theme
# │   ├── download_base_system
# │   │   └── bootstrap_ubuntu_root -> new_building_os/
# │   ├── mount_folders
# │   ├── setup_apt
# │   │   └── configure_ubuntu_sources
# │   ├── apply_moalgebry_mods
# │   │   └── /root/mods/install_all_mods.sh [inside the Moalgebry chroot]
# │   ├── umount_folders
# │   ├── prepare_live_grub_font
# │   ├── prepare_live_grub_theme
# │   └── export_moalgebry_payload -> squashfs, kernel, initrd, manifest, size
# ├── run_chroot_ubuntu -> image/isolinux/live-efi/ official signed bootloaders
# │   ├── bootstrap_ubuntu_root -> official_ubuntu_os/
# │   ├── configure_ubuntu_sources
# │   └── download_live_efi
# └── build_iso -> dist/*.iso + *.sha256
#     ├── generate_live_grub_config
#     └── prepare_live_efi -> efiboot.img
# =============   main  ================
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    cd "$SCRIPT_DIR"
    bind_signal
    clean
    prepare_iso_directory
    run_chroot_moalgebry
    run_chroot_ubuntu
    build_iso
    echo "$0 - Build completed."
fi
