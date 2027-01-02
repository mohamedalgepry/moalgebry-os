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
Exec=sudo -E /usr/local/bin/moalgebry-installer -D6
Icon=moalgebry
Terminal=false
Categories=System;
StartupNotify=true
DESKTOP
    # The installer belongs on the desktop, where a person who has booted the live
    # image looks first. It was reachable only from the applications menu, and the
    # CI build starts it from a session script, so nobody had ever seen it as an
    # icon. /etc/skel carries it into the live user's home at first login; the
    # executable bit and the trusted flag are what make a .desktop file on the
    # desktop clickable in GNOME rather than a text file with a warning.
    install -d -m 0755 /etc/skel/Desktop
    install -m 0755 /usr/local/share/applications/calamares.desktop \
        /etc/skel/Desktop/moalgebry-installer.desktop
    sed -i '1i #!/usr/bin/env xdg-open' /etc/skel/Desktop/moalgebry-installer.desktop
    # The live user is made by an earlier mod (useradd --create-home live), and
    # useradd copies /etc/skel at the moment it runs. This mod runs after that, so
    # the file above never reached the live session: the desktop frame of run
    # 53190350509 shows one icon, Home, and no installer. It goes into that home
    # too, owned by that user, so it is on the desktop when the session starts.
    if id live >/dev/null 2>&1; then
        install -d -m 0755 -o live -g live /home/live/Desktop
        install -m 0755 -o live -g live /usr/local/share/applications/calamares.desktop \
            /home/live/Desktop/moalgebry-installer.desktop
        sed -i '1i #!/usr/bin/env xdg-open' /home/live/Desktop/moalgebry-installer.desktop
        chown live:live /home/live/Desktop/moalgebry-installer.desktop
        # Run at every session start, for every user: the icon is on the desktop, so
        # tell the shell it is trusted before anyone clicks it. On an installed system
        # there is no such file and the script does nothing.
        # This mod never defined `here` - the welcome mod does - and `set -u` turned
        # the reference into "line 64: here: unbound variable", which failed the image
        # build of run 53228769640. The directory is taken from this file instead.
        mod_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
        install -m 0755 "$mod_dir/files/moalgebry-desktop-trust" /usr/local/bin/moalgebry-desktop-trust
        install -d -m 0755 /etc/xdg/autostart
        cat > /etc/xdg/autostart/moalgebry-desktop-trust.desktop <<'TRUST'
[Desktop Entry]
Type=Application
Name=Desktop launcher trust
Comment=Mark the installer launcher on the desktop as trusted
Exec=/usr/local/bin/moalgebry-desktop-trust
Terminal=false
NoDisplay=true
X-GNOME-Autostart-enabled=true
TRUST
        # GNOME draws an executable launcher it has not been told to trust with the
        # file's own name and a red cross, and the click asks the person to allow it.
        # That flag lives in the user's gvfs metadata, so it is set here as that user,
        # through a session bus of their own. The frame of run 53197744193 shows
        # exactly the untrusted state: "moalgebry-installer.desktop" under the icon
        # and a red cross on it.
        # The trust flag is session state, not a file attribute: GNOME keeps it in
        # the user's gvfs metadata, which only exists while that session's bus and
        # gvfsd-metadata are running. A build-time `gio set` has neither - the first
        # attempt sat waiting for a bus that was never coming and held the image
        # build for two hours. It is set when the session starts instead, by the
        # autostart entry installed below.
    fi
    fi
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

# The words a Qt window draws for itself - the footer buttons of the installer,
# among them - come from Qt's own catalogue, not from Calamares'. Without it the
# footer is English whatever language the page is in, which is what the live
# session photographed at eight minutes: an Arabic page above "Cancel / Next /
# Back / About". qt6 is the Qt Calamares 3.3 links. The two catalogues are named
# and checked here rather than assumed, the way Calamares' own are above.
apt install -y qt6-translations-l10n --install-recommends
for qm in /usr/share/qt6/translations/qtbase_ar.qm \
          /usr/share/qt6/translations/qtdeclarative_ar.qm; do
    if [ -f "$qm" ]; then
        print_ok "Qt translation present: $qm"
    else
        print_warn "no Qt translation at $qm: Qt's own words will show English"
    fi
done
if [ -d "$calamares_translations" ]; then
    print_ok "Calamares translation files: $(ls "$calamares_translations" | tr '\n' ' ')"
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

dpkg-deb --root-owner-group --build "$src" "$tmp/moalgebry-calamares-settings.deb"
dpkg -i "$tmp/moalgebry-calamares-settings.deb"
# The launcher script carries the session's theme into Calamares. The package is
# built from this tree, where git keeps a file's executable bit only if it was
# committed with it; the bit is set here so the launcher is never shipped
# unexecutable and the desktop entry fails with "Permission denied".
chmod 0755 /usr/local/bin/moalgebry-installer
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
