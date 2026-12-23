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
# calamares-data carries /usr/share/calamares/qml, without which Calamares
# refuses to start at all: "Cowardly refusing to continue startup without a QML
# directory". Named explicitly rather than trusted to be pulled in.
if [[ $(dpkg --print-architecture) == amd64 ]]; then
    shopt -s nullglob
    patched=(/root/packages/moalgebry-calamares_*_amd64.deb)
    shopt -u nullglob
    if [[ ${#patched[@]} != 1 ]]; then
        print_error "Need exactly one packaged amd64 Moalgebry installer executable"
        exit 1
    fi
    apt install -y calamares calamares-data qml6-module-qtquick-controls "${patched[0]}" --install-recommends
    test -x /usr/libexec/moalgebry-calamares
    # Override the menu entry using XDG precedence. The Ubuntu package's own
    # files remain untouched. Keep its existing privileged launch mechanism.
    install -d -m 0755 /usr/local/share/applications
    cat > /usr/local/share/applications/calamares.desktop <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=Install Moalgebry
Name[ar]=تثبيت Moalgebry
Comment=Install Moalgebry from the live image
Exec=sudo -E /usr/libexec/moalgebry-calamares -D6
Icon=moalgebry
Terminal=false
Categories=System;
StartupNotify=true
DESKTOP
else
    apt install -y calamares calamares-data qml6-module-qtquick-controls --install-recommends
    print_warn "The branded installer executable is built and tested on amd64 only"
fi
# Calamares' unpackfs module copies the mounted squashfs into the target with
# rsync, and this image did not have it: the install died at "rsync failed with
# error code 127" - command not found - after mounting the image successfully, and
# every job after it was skipped. squashfs-tools is named for the same reason, the
# module runs unsquashfs -l to list the image before copying it.
# The installer's own words come from Calamares' translations, and the branding's
# words come from a `lang` directory beside branding.desc (Calamares looks for
# lang/calamares-<component>_<locale>.qm). Both are checked here rather than assumed:
# an installer that silently falls back to English is exactly what an earlier run
# photographed and reported as "Arabic" because the build was asked for in Arabic.
calamares_translations=/usr/share/calamares/translations
if [ -d "$calamares_translations" ]; then
    for locale in ar de fr es; do
        if [ ! -f "$calamares_translations/calamares_${locale}.qm" ]; then
            print_warn "no Calamares translation for ${locale}: that language will show English"
        fi
    done
else
    print_warn "Calamares installed no translations at all: every language will show English"
fi

apt install -y rsync squashfs-tools --install-recommends
for tool in rsync unsquashfs mount; do
    command -v "$tool" >/dev/null || {
        print_error "$tool is missing: the installer cannot unpack the image without it"
        exit 1
    }
done
judge "Install Calamares"

# Calamares is a Qt application and drew itself in Qt's own grey, which looks like
# nothing else on the system. The GTK platform theme makes Qt take our GTK theme,
# colours, font and text shaping - Arabic included - from the same place every
# other application does. Both Qt majors are installed because which one this
# Calamares links against is the package's business, not ours.
print_ok "Making Qt follow our GTK look..."
for pkg in qt5-gtk-platformtheme qt6-gtk-platformtheme; do
    if apt install -y --no-install-recommends "$pkg" >/dev/null 2>&1; then
        print_ok "installed $pkg"
    else
        print_warn "$pkg is not available in this archive"
    fi
done
if ! grep -q '^QT_QPA_PLATFORMTHEME=' /etc/environment 2>/dev/null; then
    printf 'QT_QPA_PLATFORMTHEME=gtk3\n' >> /etc/environment
fi
judge "Make Qt follow our GTK look"

print_ok "Building the Moalgebry Calamares settings package..."
src="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/package"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

# Branding images come from our own branding package, which mod 87 installs
# first, so the installer shows the same emblem and lockup as the rest of the
# system rather than a second copy that can drift.
branding="$src/etc/calamares/branding/moalgebry"

# A handful of strings have no Arabic in the Calamares package this image carries:
# the footer's buttons and the locale page's Change.... Calamares keeps its own
# translations inside its libraries, so there is no catalogue file to add them to; the
# one catalogue it reads from disk is the branding's own lang directory, under the name
# calamares-<component>_<locale>.qm. That is where these go, and only these.
#
# The tools that build it are not on the PATH under the names one would expect: Qt 6
# ships lrelease6, and lrelease only as /usr/lib/qt6/bin/lrelease, so asking for
# "lrelease" alone quietly skipped this step for two builds.
lang_src="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lang/moalgebry-ar.ts"
if [ -f "$lang_src" ]; then
    apt install -y --no-install-recommends qt6-l10n-tools >/dev/null 2>&1 || true
    lrelease_bin=""
    for candidate in lrelease6 lrelease /usr/lib/qt6/bin/lrelease; do
        if command -v "$candidate" >/dev/null 2>&1; then
            lrelease_bin=$(command -v "$candidate")
            break
        fi
    done
    if [ -n "$lrelease_bin" ]; then
        mkdir -p "$branding/lang"
        built=0
        # Both spellings of the language: Calamares asks for the full locale first and
        # then for the bare language, and which of them it reaches is not worth betting on.
        for locale_name in ar ar_SA; do
            target="$branding/lang/calamares-moalgebry_${locale_name}.qm"
            if "$lrelease_bin" "$lang_src" -qm "$target" >/dev/null 2>&1 && [ -s "$target" ]; then
                built=$((built + 1))
            else
                rm -f "$target"
            fi
        done
        if [ "$built" -gt 0 ]; then
            print_ok "Added the installer's own Arabic strings to the branding catalogue"
        else
            print_warn "the branding catalogue would not build; the installer keeps the strings it ships with"
        fi
    else
        print_warn "qt6-l10n-tools is not available: the installer's own Arabic strings were not added"
    fi
fi

dpkg-deb --root-owner-group --build "$src" "$tmp/moalgebry-calamares-settings.deb"
dpkg -i "$tmp/moalgebry-calamares-settings.deb"
judge "Install the Moalgebry Calamares settings"

# Bake the optional driver helper into the squashfs without installing it.
# build.sh excludes apt/archives from the squashfs, so use our own cache.
driver_version=$(sed -n 's/^Version: //p' /root/packages/src/moalgebry-proprietary-drivers/DEBIAN/control)
driver_deb="/root/packages/moalgebry-proprietary-drivers_${driver_version}_all.deb"
install -D -m 0644 "$driver_deb" /var/cache/moalgebry-installer/moalgebry-proprietary-drivers.deb
judge "Stage optional driver helper in the ISO"

# Calamares reads its configuration from /etc/calamares, which the settings
# package owns. The live session starts it through the desktop entry the
# framework ships; no autostart file of ours is needed.
print_ok "Calamares configured with our branding and our install flow."

# Test-only: the same installer with no questions, so ci/plain-install.py can
# install the image without a person at the keyboard. Only present when the
# builder set MOALGEBRY_CI_INSTALL=1, which never happens for a shipped image.
if grep -qs '^MOALGEBRY_CI_INSTALL=1$' /root/moalgebry-ci.env; then
    print_ok "Installing the test-only unattended install configuration..."
    rm -rf /etc/calamares-ci
    cp -r /etc/calamares /etc/calamares-ci
    cp -r /root/calamares-ci/. /etc/calamares-ci/
    # -c makes the config directory the application data directory too, and
    # Calamares refuses to start without a qml/ inside it. The real one lives in
    # /usr/share/calamares, so it is linked rather than copied.
    if [ ! -e /etc/calamares-ci/qml ] && [ -d /usr/share/calamares/qml ]; then
        ln -s /usr/share/calamares/qml /etc/calamares-ci/qml
    fi
    install -m 0755 /root/calamares-ci/run-install.sh /usr/local/bin/moalgebry-ci-install
    install -D -m 0755 /root/calamares-ci/boot-benchmark-generator \
        /etc/systemd/system-generators/moalgebry-ci-boot-benchmark
    # A flag rather than a second autostart entry: the session report is known to
    # run, and a second .desktop in the same directory did not. One launcher,
    # one place to look when it does not happen.
    install -m 0644 /dev/null /etc/moalgebry-ci-install
    # The live system's own devices must not look like install targets. zram can
    # hold the live overlay and the ISO is a loop device, so a partitioner that
    # picks either one kills the system it is running on.
    cat > /etc/udev/rules.d/99-moalgebry-ci-hide.rules <<'EOF'
# Test-only: hide the live system's loop and zram devices from the installer.
SUBSYSTEM=="block", KERNEL=="loop*", ENV{UDISKS_IGNORE}="1"
SUBSYSTEM=="block", KERNEL=="zram*", ENV{UDISKS_IGNORE}="1"
EOF
    judge "Install the test-only install configuration"
fi
