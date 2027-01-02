#!/bin/bash
set -e
set -o pipefail
set -u

# The visual identity arrives as packages from the design track. Two routes are
# supported and the vendored one is used when .debs are present in this mod:
# that keeps the image buildable before our repository is hosting them, and the
# apt route is what a real user will use once it is.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
shopt -s nullglob
if [[ -f /root/moalgebry-repo.env ]]; then
    # shellcheck disable=SC1091
    . /root/moalgebry-repo.env
fi
# Every package this mod installs, in one list, so both routes install the same
# set and the archive route can be read as exactly what a user's machine does.
theme_packages=(
    moalgebry-gtk-theme
    # The Shell stylesheet that rounds the taskbar corners. It depends on the
    # user-theme extension, which apt brings in with it, and desktop-defaults
    # enables that extension so the stylesheet is actually applied.
    moalgebry-shell-theme
    # The two Windows-shaped sets used to be left out because the plan was to
    # reproduce Microsoft's artwork, which we have no licence to give away. They
    # are drawn for this image instead - every glyph is a shape our own build
    # script draws, on a tile it draws - so they are installed and published like
    # any other package, and the welcome window's list has all three looks.
    moalgebry-icons-win11
    moalgebry-icons-win10
    moalgebry-icons-mac
    # WhiteSur, the Mac-shaped GTK and GNOME Shell theme (MIT).
    moalgebry-theme-mac
    # The two Windows-shaped themes, built from their own source at a pinned
    # commit (GPL-3.0, licence and attribution inside the package). They are
    # shapes of their own next to ours, not replacements for it: our own theme
    # stays the default and stays installed.
    moalgebry-theme-fluent
    moalgebry-theme-win11
    # The dock that can hide. Installed always, enabled only by the Mac-shaped
    # look: the image's own dock has no autohide key, so the look that needs one
    # brings its own.
    moalgebry-dash-to-dock
    # Fluent is the default; Flat is the second option, installed so it can be
    # picked without a download, and it inherits from Fluent.
    moalgebry-icons-fluent
    # The alternative icon set he picked, so the choice in Settings and in the
    # welcome window is real rather than a dropdown entry that falls back.
    moalgebry-icons-clear
    moalgebry-icons-flat
    # The login screen's own identity. GDM reads a separate dconf database, so
    # this is its own package rather than keys in the session defaults.
    moalgebry-login-defaults
    moalgebry-wallpapers
    moalgebry-fonts
    moalgebry-desktop-defaults
)
# The theme packages live once, in the repository's packages/ directory, which
# the builder copies into the chroot. The mod-local directory is kept as a
# fallback for building a single mod outside the full image.
vendored=()
for deb in /root/packages/moalgebry-*.deb "$here"/packages/*.deb; do
    # The live build must not install the optional driver helper via this glob.
    case ${deb##*/} in
        moalgebry-proprietary-drivers_*.deb|moalgebry-calamares_*.deb) ;;
        *) vendored+=("$deb") ;;
    esac
done

# moalgebry-desktop-defaults needs dconf-cli for its own postinst, and the base
# does not carry it. Both routes need it, so it comes first either way.
if ! command -v dconf >/dev/null 2>&1; then
    apt update
    apt install -y dconf-cli
fi

# A Depends that names an Ubuntu package has to be satisfied before ours are
# configured, or the first dpkg --configure -a stops on it: that is what printed
# "dependency problems prevent configuration of moalgebry-shell-theme" in every build
# so far, and the build then had to ask apt for the missing half in the middle of the
# install. The extension comes first, so the install is one order and no repair.
if ! dpkg -s gnome-shell-extension-user-theme >/dev/null 2>&1; then
    if ! apt-get install -y gnome-shell-extension-user-theme; then
        apt-get update
        apt-get install -y gnome-shell-extension-user-theme
    fi
    judge "Install the user-theme extension the shell stylesheet depends on"
fi

# From the tree, always, through the same helper every mod uses: the copies in
# /root/packages are the ones this build was made from, and asking apt for them made
# the build depend on our archive being reachable. The archive stays as the fallback
# for a tree without them, and for the machines that install the image later.
if compgen -G "/root/packages/moalgebry-*.deb" >/dev/null; then
    install_our_packages "${theme_packages[@]}"
    judge "Install the theme packages from the tree"
    # Say which file each one came from, so the build log answers the question later.
    for pkg in "${theme_packages[@]}"; do
        printf '  %s %s\n' "$pkg" "$(ls /root/packages/"${pkg}"_*.deb 2>/dev/null | head -1)"
    done
elif [[ -n "${MOALGEBRY_THEME_PACKAGE:-}" ]]; then
    print_ok "Installing the theme package from the configured repository..."
    apt update
    # shellcheck disable=SC2086
    apt install -y ${MOALGEBRY_THEME_PACKAGE} --install-recommends
    judge "Install the theme package"
else
    print_ok "No theme packages available; keeping the interim identity."
    exit 0
fi

# Dash to Panel is ours to carry: it is not in the Ubuntu archive, and the
# desktop defaults enable its uuid. The package is built from the vendored
# upstream source by ci/build-dtp-package.sh and published in our archive, so
# the image installs it the same way a user's machine would; the copy in
# /root/packages is the fallback for a build with no archive configured.
dtp_package=gnome-shell-extension-dashtopanel
install_our_package "$dtp_package"
judge "Install Dash to Panel"

# The accent override is a gschema override, and it only takes effect once it is
# compiled. The package's postinst does that, and this repeats it here because a
# chroot install can leave the compiled cache stale.
if command -v glib-compile-schemas >/dev/null 2>&1; then
    glib-compile-schemas /usr/share/glib-2.0/schemas || true
fi

# And it is read back, because "compiled" and "compiled with our override in it"
# are two different states and only the second one ships our colour. One image
# went out with Ubuntu's orange accent while the override sat on disk: the
# switches, the selection bar and the buttons in our own window all took the
# default, and nothing in the build said a word.
override=/usr/share/glib-2.0/schemas/99_moalgebry.gschema.override
compiled=/usr/share/glib-2.0/schemas/gschemas.compiled
if [ -f "$override" ] && [ -f "$compiled" ] && [ "$compiled" -ot "$override" ]; then
    print_error "gschemas.compiled is older than the accent override: the image would ship the wrong accent"
    exit 1
fi
if command -v gsettings >/dev/null 2>&1; then
    accent="$(GSETTINGS_BACKEND=memory gsettings get org.gnome.desktop.interface accent-color 2>/dev/null || echo '?')"
    print_ok "accent colour in the compiled schemas: $accent"
    case "$accent" in
        *teal*) ;;
        *)
            print_error "the compiled schemas do not say teal for accent-color: $accent"
            exit 1
            ;;
    esac
fi

print_ok "Installing the small-size emblem and the calendar launcher..."
here_files="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/files"
install -m 0644 "$here_files/moalgebry-emblem-small.svg" /usr/share/pixmaps/moalgebry-emblem-small.svg
# A raster copy as well: a symbolic SVG handed to a shell widget is recoloured to
# the theme's foreground, which turned the Start button grey. A PNG keeps its own
# colours.
install -m 0644 "$here_files/moalgebry-emblem-small-48.png" /usr/share/pixmaps/moalgebry-emblem-small-48.png
install -m 0644 "$here_files/moalgebry-emblem-small-64.png" /usr/share/pixmaps/moalgebry-emblem-small-64.png
install -m 0644 "$here_files/moalgebry-calendar.svg" /usr/share/pixmaps/moalgebry-calendar.svg
# The wallpapers package ships the emblem as thin line art at every size, which at
# 16 to 48px reads as a faint wireframe. The same file names are overwritten here
# with the solid drawing, so the dock, the About panel, the lock-screen avatar and
# the app grid all show the mark the way it is drawn on the taskbar button.
for size in 16 22 24 32 48 64 96 128 192 256 512 1024; do
    dir="/usr/share/icons/hicolor/${size}x${size}/apps"
    install -d -m 0755 "$dir"
    install -m 0644 "$here_files/emblem-set/${size}.png" "$dir/moalgebry-emblem.png"
done
install -m 0644 "$here_files/emblem-set/moalgebry-emblem.svg" /usr/share/pixmaps/moalgebry-emblem.svg
install -d -m 0755 /usr/share/icons/hicolor/scalable/apps
install -m 0644 "$here_files/emblem-set/moalgebry-emblem.svg" /usr/share/icons/hicolor/scalable/apps/moalgebry-emblem.svg
# The applications button in the dock the Mac-shaped look brings. That look has no
# panel and no Start button, so its one applications button is the dock's, and
# dash-to-dock asks for view-app-grid-user-symbolic: Adwaita ships the plain
# view-app-grid-symbolic and nothing under that name, so the button was GNOME's dot
# grid while every other look carried our emblem. A symbolic icon is painted in the
# shell's own foreground colour, so the mark reads white on the dock rather than
# cyan; the shape is ours either way.
install -d -m 0755 /usr/share/icons/hicolor/scalable/actions
install -m 0644 "$here_files/moalgebry-emblem-small.svg" \
    /usr/share/icons/hicolor/scalable/actions/view-app-grid-user-symbolic.svg
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -f -t /usr/share/icons/hicolor >/dev/null 2>&1 || true
fi
# A launcher in /usr/local/share/applications wins over the packaged one, so the
# Calendar entry can point at an icon with no date written on it without touching
# the package that owns the original.
install -d -m 0755 /usr/local/share/applications
install -m 0644 "$here_files/org.gnome.Calendar.desktop" /usr/local/share/applications/org.gnome.Calendar.desktop
# "GDebi Package Installer" is cut to "GDebi Package I..." in the app grid. The
# short name is the one people use for it anyway, and this entry is ours to name.
install -m 0644 "$here_files/gdebi.desktop" /usr/local/share/applications/gdebi.desktop
judge "Install the small emblem and the calendar launcher"

# The Dash to Panel version this image actually ships, read from the installed
# extension rather than typed here: the notification compares it with the value
# recorded in dconf, and a number that drifts from the package brings the
# notification back.
dtp_version="$(sed -n 's/.*"version"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' \
    /usr/share/gnome-shell/extensions/dash-to-panel@jderose9.github.com/metadata.json 2>/dev/null | head -1)"
if [[ -z "$dtp_version" ]]; then
    dtp_version=74
    print_warn "Dash to Panel is not installed; recording version $dtp_version anyway"
fi
print_ok "Recording Dash to Panel version $dtp_version so it does not announce itself"

print_ok "Applying the theme defaults..."
install -d -m 0755 /etc/dconf/db/local.d /etc/dconf/profile
# The profile must list the system database or nothing below takes effect.
cat > /etc/dconf/profile/user <<'EOF'
user-db:user
system-db:local
EOF
# The interim wallpaper and the theme's own wallpaper must not both be present:
# they set the same keys and the later file would silently win.
rm -f /etc/dconf/db/local.d/00-moalgebry
# Numbered above the desktop-defaults package's own 90-moalgebry, because the look
# is what decides the theme: that file carries gtk-theme and icon-theme as fixed
# values, and a higher number wins in dconf. The Fluent and Win11-shaped looks were
# written into this file and then overwritten by that one, so every image shipped our
# own theme with a different look selected.
bash "$here/files/render-theme-dconf.sh" > /etc/dconf/db/local.d/91-moalgebry-theme

# The terminal, in our colours, from the first launch. GNOME Terminal keeps its
# profiles in dconf, so the profile is a system default: it applies to every user
# and the person can still change it, which a locked key would not allow. JetBrains
# Mono is in the image and carries the Latin half; Pango falls back to Cairo for
# Arabic, which is the other font the image ships.
cat > /etc/dconf/db/local.d/92-moalgebry-terminal <<'TERMINAL'
[org/gnome/terminal/legacy]
profiles:/default='9f1f5c1a-3f4b-4a7e-9c1d-7b2e6a0c5d31'
profiles:/list=['9f1f5c1a-3f4b-4a7e-9c1d-7b2e6a0c5d31']

[org/gnome/terminal/legacy/profiles:/:9f1f5c1a-3f4b-4a7e-9c1d-7b2e6a0c5d31]
visible-name='Moalgebry'
use-theme-colors=false
background-color='#0E1A1F'
foreground-color='#E8F4F6'
bold-color='#E8F4F6'
cursor-colors-set=true
cursor-background-color='#12D8EE'
cursor-foreground-color='#0E1A1F'
highlight-colors-set=true
highlight-background-color='#12D8EE'
highlight-foreground-color='#0E1A1F'
use-transparent-background=false
font='JetBrains Mono 11'
palette=['#0E1A1F','#E5484D','#3FBF8F','#E0B341','#3D8BE0','#A277D9','#12D8EE','#C9D6DA','#3C4A50','#FF6B6F','#5AD7A6','#F2C866','#6BA6F0','#BE9BE8','#5BE3F5','#E8F4F6']
TERMINAL

# dconf rejects a key file whole for one bad line, and the session then falls back
# to GNOME's own defaults with nothing to say why. Compile the file here, before the
# image is built, and stop with dconf's own words: they name the file and the line.
dconf_check_dir=$(mktemp -d)
dconf_check_output=$(dconf compile "$dconf_check_dir/db" /etc/dconf/db/local.d 2>&1) || true
if [ -n "$dconf_check_output" ]; then
    printf '%s\n' "$dconf_check_output" >&2
    rm -rf "$dconf_check_dir"
    print_error "dconf rejected the theme defaults (see the line above)"
    exit 1
fi
rm -rf "$dconf_check_dir"
if command -v dconf >/dev/null 2>&1; then
    dconf update || true
fi
judge "Apply the theme defaults"

# The proof that the extension loaded, not merely installed: the running session
# writes its extension list to the serial console, where the harness reads it.
print_ok "Adding the session report for the boot check..."
# The report has to reach the serial console, which belongs to root: run as the
# live user, writing to /dev/ttyS0 fails with permission denied and the harness
# then has no way to tell a session from a black screen.
install -d /etc/xdg/autostart /usr/local/bin
cat > /usr/local/bin/moalgebry-ci-report <<'EOF'
#!/bin/sh
# Test-only evidence: what the running session actually is. Everything here is
# read from the session itself, so a desktop that fails to paint cannot pass.
sleep 20
exec >/dev/ttyS0 2>&1
# The session's display and bus, needed by every command below. They used to be
# exported only inside the showcase block, so in any other run the diagnostics
# printed empty values and the panel probe said "the given address is empty".
export DISPLAY=:0
export DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus
for candidate in /run/user/1000/gdm/Xauthority /run/user/1000/.Xauthority; do
    if [ -f "$candidate" ]; then export XAUTHORITY="$candidate"; break; fi
done
echo "=== session ==="
echo "user: $(id -un)  display: ${DISPLAY:-none}  wayland: ${WAYLAND_DISPLAY:-none}"
echo "=== boot timing ==="
# Numbers, not impressions. Firmware/loader/kernel/userspace, then what took the
# time, then how long the machine had been up when this report ran.
systemd-analyze 2>&1 || true
echo "--- blame ---"
systemd-analyze blame 2>&1 | head -20 || true
echo "--- critical chain ---"
systemd-analyze critical-chain 2>&1 | tail -20 || true
echo "--- uptime at report ---"
cat /proc/uptime || true
echo "=== extensions on disk ==="
ls -1 /usr/share/gnome-shell/extensions/ 2>/dev/null || echo "(none)"
echo "=== extension settings in the image ==="
grep -h 'enabled-extensions' /etc/dconf/db/local.d/* 2>/dev/null || echo "(no enabled-extensions)"
echo "=== shell and extension errors this boot ==="
journalctl -b -o cat --no-pager 2>/dev/null | grep -iE 'arcmenu|moalgebry-panel|JS ERROR|extension.*(error|failed)' | tail -25 || echo "(no shell errors)"
echo "=== extension state, asked of the shell ==="
for uuid in arcmenu@arcmenu.com moalgebry-panel@moalgebry dash-to-panel@jderose9.github.com; do
    echo "-- $uuid"
    sudo -u live env XDG_RUNTIME_DIR=/run/user/1000 \
        DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
        gnome-extensions info "$uuid" 2>&1 | head -8 || true
done
echo "=== what the session thinks is enabled ==="
sudo -u live env XDG_RUNTIME_DIR=/run/user/1000 \
    DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
    dconf read /org/gnome/shell/enabled-extensions 2>&1 || true
sudo -u live env XDG_RUNTIME_DIR=/run/user/1000 \
    DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
    dconf read /org/gnome/shell/extensions/dash-to-panel/panel-element-positions 2>&1 | head -3 || true
echo "=== extensions ==="
# Root has no session bus, so ask the live user's session directly; the empty
# answer from root's own environment looked like "no extensions enabled".
if [ -S /run/user/1000/bus ]; then
    sudo -u live DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
        gnome-extensions list --enabled || true
else
    echo "(no session bus for uid 1000)"
fi
echo "=== shell ==="
gnome-shell --version || true
echo "=== gdm ==="
journalctl -b -u gdm -o cat --no-pager | tail -30 || true
echo "=== gnome-shell log ==="
journalctl -b -o cat --no-pager | grep -iE 'gnome-shell|js error|extension' | tail -40 || true
echo "=== what the session thinks the desktop looks like ==="
for key in color-scheme accent-color gtk-theme icon-theme font-name; do
    printf '%s: %s\n' "$key" \
        "$(sudo -u live env XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus dconf read "/org/gnome/desktop/interface/$key" 2>&1 | head -1)"
done
# Where the value came from, not just what it is: the shipped default and the
# user's own database are different answers to the same question.
echo "=== colour scheme, by source ==="
printf 'shipped default: %s\n' "$(grep -h '^color-scheme=' /etc/dconf/db/local.d/91-moalgebry-theme 2>/dev/null || echo '(no line)')"
printf 'user database: %s\n' "$(sudo -u live env XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus dconf dump /org/gnome/desktop/interface/ 2>&1 | grep -E 'color-scheme|icon-theme' | tr '\n' ' ')"
echo "=== dash-to-panel settings ==="
# The values the session actually has, not the defaults we wrote: if the panel is
# laid out wrong at some screen size, the first question is which numbers it used.
for key in panel-position panel-size panel-sizes panel-lengths taskbar-position appicon-margin; do
    printf '%s: %s\n' "$key" \
        "$(sudo -u live env DISPLAY=:0 XAUTHORITY="${XAUTHORITY:-$(ls /run/user/1000/.mutter-Xwaylandauth.* 2>/dev/null | head -1)}" \
            DBUS_SESSION_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS" \
            gsettings get org.gnome.shell.extensions.dash-to-panel "$key" 2>/dev/null)"
done
printf 'favorite-apps: %s\n' \
    "$(sudo -u live env DISPLAY=:0 XAUTHORITY="${XAUTHORITY:-$(ls /run/user/1000/.mutter-Xwaylandauth.* 2>/dev/null | head -1)}" \
        DBUS_SESSION_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS" \
        gsettings get org.gnome.shell favorite-apps 2>/dev/null)"
echo "=== panel probe ==="
# What the panel contains, and where. Zero children and children pushed off the
# left edge are different bugs and a screenshot cannot tell them apart.
sudo -u live env DISPLAY=:0 XAUTHORITY="${XAUTHORITY:-$(ls /run/user/1000/.mutter-Xwaylandauth.* 2>/dev/null | head -1)}" \
    DBUS_SESSION_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS" \
    gdbus call --session --dest org.gnome.Shell --object-path /org/gnome/Shell \
    --method org.gnome.Shell.Eval \
    'let p=Main.panel; let tb=p.statusArea.dashtopanelTaskbar; if(!tb){ "no taskbar actor" } else { let c=tb.get_children(); "children="+c.length+" xs="+c.slice(0,8).map(a=>a.x).join(",")+" panelw="+p.width+" panelh="+p.height }' \
    2>&1 || echo "panel probe failed"
echo "=== end report ==="
# Test-only showcase: the frames main asked for. The About panel and the lock
# screen are opened from inside the session, and each step is announced on the
# serial console so the harness knows when to take the picture.
if [ -e /etc/moalgebry-showcase ]; then
    sleep 5
    # Every window photographed below is started as a Wayland client of the live
    # session, not as an X client on :0. The difference is visible in the frames:
    # launched through Xwayland the windows map with the right size and are never
    # painted, and the shell marks them unresponsive five seconds later, which is
    # what "Welcome to Moalgebry is not responding" over an empty desktop was.
    wayland_socket=$(ls /run/user/1000/wayland-* 2>/dev/null | head -1)
    as_live() {
        sudo -u live env \
            XDG_RUNTIME_DIR=/run/user/1000 \
            WAYLAND_DISPLAY="$(basename "${wayland_socket:-wayland-0}")" \
            DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
            "$@"
    }
    echo "--- showcase environment ---"
    printf 'wayland socket: %s\n' "${wayland_socket:-none}"
    printf 'session type: %s\n' "$(loginctl show-session "$(loginctl list-sessions --no-legend | awk '$3=="live"{print $1; exit}')" -p Type --value 2>/dev/null)"
    # The session user, not root: gnome-software refuses to run as root outright,
    # and a program started as root cannot reach the session bus, which is what
    # "Unable to acquire session bus: The connection is closed" was in the last run.
    show() {
        name="$1"; wait_for="$2"; shift 2
        as_live "$@" > "/tmp/show-$name.log" 2>&1 &
        sleep "$wait_for"
        echo "=== $name shown ==="
        echo "--- $name output ---"
        cat "/tmp/show-$name.log" 2>/dev/null || true
        sleep 25
        pkill -u live -f "$1" 2>/dev/null || true
        sleep 4
    }

    # The screen blanks after a few idle minutes, and a blanked screen is a black
    # picture. This goes on before the first picture, not after the last.
    as_live gsettings set org.gnome.desktop.session idle-delay 0 >/dev/null 2>&1 || true
    as_live gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-ac-type nothing >/dev/null 2>&1 || true

    echo "--- welcome before launch ---"
    ps -u live -o pid,etime,cmd --no-headers | grep -i 'moalgebry-welcome' | grep -v grep || echo "(none running)"
    pkill -u live -f moalgebry-welcome || true
    sleep 2
    # The watchdog stays: if the window never appears again, its stack says why
    # rather than leaving a blank desktop to be interpreted.
    as_live env PYTHONUNBUFFERED=1 timeout 240 python3 -c '
import faulthandler, sys
faulthandler.dump_traceback_later(90, repeat=False)
sys.argv = ["moalgebry-welcome"]
path = "/usr/local/bin/moalgebry-welcome"
exec(compile(open(path).read(), path, "exec"))
' > /tmp/welcome.out 2>&1 &
    # A GTK window's first frame is drawn by llvmpipe on an emulated CPU, so it can
    # take far longer than the five seconds after which the shell calls a program
    # unresponsive. The wait is long on purpose: the picture is the test.
    sleep 150
    echo "=== welcome shown ==="
    echo "--- welcome output ---"
    cat /tmp/welcome.out 2>/dev/null || true
    sleep 30
    pkill -u live -f moalgebry-welcome || true
    sleep 4

    # Every place the name a person meets is written down, with the exact string,
    # so a disagreement between them is visible instead of argued about.
    echo "--- identity strings ---"
    for f in /etc/os-release /usr/lib/os-release; do
        [ -f "$f" ] || continue
        echo "[$f]"
        grep -E '^(NAME|PRETTY_NAME|VERSION|VERSION_ID|ID|ID_LIKE|LOGO|HOME_URL|VERSION_CODENAME)=' "$f" || true
    done
    echo "[calamares branding]"
    grep -E '^  (productName|shortProductName|version|versionedName|shortVersionedName|bootloaderEntryName):'         /etc/calamares/branding/moalgebry/branding.desc 2>/dev/null || echo "(no branding.desc)"
    echo "[favourite apps]"
    as_live gsettings get org.gnome.shell favorite-apps 2>/dev/null || true
    # The application inventory, read from the entries the session will actually
    # show rather than from a package list: file, name, categories, whether it is
    # hidden, and what it runs.
    echo "--- applications ---"
    for entry in /usr/share/applications/*.desktop /usr/local/share/applications/*.desktop; do
        [ -f "$entry" ] || continue
        name=$(sed -n 's/^Name=//p' "$entry" 2>/dev/null | head -1)
        cats=$(sed -n 's/^Categories=//p' "$entry" 2>/dev/null | head -1)
        nodisp=$(sed -n 's/^NoDisplay=//p' "$entry" 2>/dev/null | head -1)
        exec=$(sed -n 's/^Exec=//p' "$entry" 2>/dev/null | head -1)
        printf 'APP|%s|%s|%s|%s|%s\n' "$(basename "$entry")" "$name" "$cats" "${nodisp:-false}" "$exec"
    done
    echo "--- applications end ---"
    echo "[processes in the session]"
    ps -u live -o pid,cmd --no-headers | grep -vE 'grep|dbus|gvfs|xdg|gsd-|ibus|at-spi|pipewire|wireplumber|evolution|goa|tracker|localsearch|gjs|gnome-shell' | head -20
    echo "--- first-run processes ---"
    ps -u live -o pid,cmd --no-headers | grep -iE 'initial-setup|tour' | grep -v grep || echo "(none)"
    echo "--- control center panels ---"
    as_live gnome-control-center --list 2>&1 | head -40 || true

    show settings 90 gnome-control-center background
    show software 180 gnome-software
    show about 90 gnome-control-center system

    # A blanked display is a black frame. Keep the screen awake so the lock
    # screen can actually be photographed.
    as_live gsettings set org.gnome.desktop.session idle-delay 0 >/dev/null 2>&1 || true
    as_live gdbus call --session --dest org.gnome.ScreenSaver \
        --object-path /org/gnome/ScreenSaver \
        --method org.gnome.ScreenSaver.Lock >/dev/null 2>&1 \
        || loginctl lock-sessions || true
    sleep 8
    echo "=== locked ==="
    sleep 10
fi
# Test-only: run the unattended install from here, because this report is the
# one thing the session is known to run. The installer announces itself on the
# serial console, which is what the harness waits for.
# Can a program inside the guest press a button by its accessibility name? The
# harness drives the installer with keystrokes today, and a keystroke is eaten by
# whatever holds the focus. AT-SPI names the button itself, so the answer is
# printed on the serial console once per session instead of guessed.
echo "atspi: $(python3 -c 'import gi; gi.require_version("Atspi", "2.0"); from gi.repository import Atspi; print("available")' 2>&1 | tail -1)"
# The installer's desktop icon, and the test the live session's first window uses
# to recognise a live session, are both printed here: a frame shows what is drawn,
# and this shows what is there. The window is suppressed in a CI build (it would
# sit on top of the installer), so the value of its own test is the honest answer
# a run can carry.
echo "live desktop:"
ls -l /home/live/Desktop 2>&1
# The desktop launcher is only drawn if the session turns the icons on, and that is
# a script this image installs and an autostart entry that runs it. Both are read
# here from inside the session rather than from the repository.
echo "desktop trust entry: $(ls -l /etc/xdg/autostart/moalgebry-desktop-trust.desktop 2>&1)"
echo "desktop trust script: $(ls -l /usr/local/bin/moalgebry-desktop-trust 2>&1)"
echo "desktop trust last run: $(cat /tmp/moalgebry-desktop-trust 2>&1)"
echo "desktop trust log:"
cat /tmp/moalgebry-desktop-trust.log 2>&1 | tail -20
# Why nothing is drawn, now that the write is known to land and ding is known to
# run (run 53293518348: the log above shows the value written, the journal shows
# its process). Everything below is a read: it changes nothing, and it answers the
# next question - whether ding is in the shell's disabled list, what its own
# settings are, which directory it treats as the desktop, and what it said.
live_env="XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus"
echo "ding state:"
sudo -u live env $live_env gnome-extensions info ding@rastersoft.com 2>&1 | sed -n '1,12p'
echo "disabled-extensions: $(sudo -u live env $live_env gsettings get org.gnome.shell disabled-extensions 2>&1)"
echo "desktop dir: $(sudo -u live env HOME=/home/live xdg-user-dir DESKTOP 2>&1)"
echo "ding settings:"
sudo -u live env $live_env gsettings list-recursively org.gnome.shell.extensions.ding 2>&1 | head -40
echo "ding journal:"
journalctl -b -q --no-pager 2>/dev/null | grep -iE 'ding@rastersoft|desktop-icons' | tail -40
if [ -e /etc/moalgebry-ci-install ]; then
    /usr/local/bin/moalgebry-ci-install
fi
EOF
chmod 0755 /usr/local/bin/moalgebry-ci-report
# The report is test scaffolding, and it used to be installed unconditionally:
# every login of a shipped machine ran a script that slept twenty seconds and
# wrote to a serial console that is not there. It is staged only for a build that
# asked for a test, so a release image carries none of it.
if grep -qsE '^MOALGEBRY_(CI_SHOWCASE|CI_INSTALL|CI_GREETER|STARTMENU)=1$' /root/moalgebry-ci.env; then
    cat > /etc/xdg/autostart/moalgebry-ci-report.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=Moalgebry CI report
Exec=sudo -n /usr/local/bin/moalgebry-ci-report
X-GNOME-Autostart-enabled=true
NoDisplay=true
EOF
else
    rm -f /etc/xdg/autostart/moalgebry-ci-report.desktop /usr/local/bin/moalgebry-ci-report
fi
# The installed system has no session report of its own: the harness needs to
# know how long a boot from disk takes, split the way a person experiences it -
# firmware to kernel, kernel, initrd, userspace to the login screen - and the
# only place that can be measured is inside the booted system. This runs there,
# on CI builds only, and writes the numbers to the serial console.
cat > /usr/local/bin/moalgebry-ci-bootreport <<'REPORT'
#!/bin/sh

# The console is read from the top, and a block at the end of this report never
# reaches the harness: the shell's own answer about our Start menu is printed here,
# as soon as the session is up and before the long diagnostics, and kept in a file.
(
    for _ in $(seq 1 150); do
        pgrep -u 1000 -x gnome-shell >/dev/null 2>&1 && break
        sleep 2
    done
    sleep 8
    account=$(id -nu 1000 2>/dev/null || echo live)
    bus="unix:path=/run/user/1000/bus"
    {
        echo "=== ci-shell ==="
        echo "extensions in the image: $(ls -1 /usr/share/gnome-shell/extensions 2>/dev/null | tr '\n' ' ')"
        echo "enabled-extensions: $(timeout 20 runuser -u "$account" -- dbus-run-session -- gsettings get org.gnome.shell enabled-extensions 2>&1 | head -3 | tr '\n' ' ')"
        echo "disable-user-extensions: $(timeout 20 runuser -u "$account" -- dbus-run-session -- gsettings get org.gnome.shell disable-user-extensions 2>&1 | head -3 | tr '\n' ' ')"
        echo "arcmenu owns its bus name: $(timeout 20 runuser -u "$account" -- env XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=$bus busctl --user list 2>/dev/null | grep -c ArcMenu)"
        echo "toggle by bus: $(timeout 20 runuser -u "$account" -- env DBUS_SESSION_BUS_ADDRESS=$bus gdbus call --session --dest com.Extensions.ArcMenu --object-path /com/Extensions/ArcMenu --method com.Extensions.ArcMenu.ToggleArcMenu 2>&1 | head -2 | tr '\n' ' ')"
        timeout 20 journalctl -b --no-pager 2>/dev/null | grep -iE 'arcmenu|gnome-shell.*extension|extension.*(error|fail)' | tail -15
        # The lines above say ArcMenu is enabled and that nothing answers to its
        # bus name, which is not yet a reason. These ask the shell itself what it
        # holds: the package that put the files there, the metadata on disk, the
        # extension list the shell reports, and the state it gives each uuid.
        echo "arcmenu package: $(dpkg-query -W -f='${Status} ${Version}' gnome-shell-extension-arcmenu 2>&1)"
        echo "arcmenu metadata: $(tr -d '\n' < /usr/share/gnome-shell/extensions/arcmenu@arcmenu.com/metadata.json 2>&1 | head -c 500)"
        echo "arcmenu files: $(ls -1 /usr/share/gnome-shell/extensions/arcmenu@arcmenu.com 2>&1 | tr '\n' ' ')"
        echo "panel metadata: $(tr -d '\n' < /usr/share/gnome-shell/extensions/moalgebry-panel@moalgebry/metadata.json 2>&1 | head -c 500)"
        echo "dtp metadata: $(tr -d '\n' < /usr/share/gnome-shell/extensions/dash-to-panel@jderose9.github.com/metadata.json 2>&1 | head -c 300)"
        echo "--- extensions the shell lists ---"
        timeout 25 runuser -u "$account" -- env XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=$bus \
            gnome-extensions list 2>&1 | tr '\n' ' '
        echo "--- what the shell holds, one extension per line ---"
        timeout 25 runuser -u "$account" -- env XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=$bus \
            gdbus call --session --dest org.gnome.Shell.Extensions --object-path /org/gnome/Shell/Extensions \
            --method org.gnome.Shell.Extensions.ListExtensions 2>&1 \
            | sed "s/}, '/}\n'/g" | grep -iE 'arcmenu|moalgebry-panel|dash-to-panel' | cut -c1-320
        echo "--- shell log from this boot, first 40 lines ---"
        timeout 25 journalctl -b -u gnome-shell -o cat --no-pager 2>&1 | head -40
        echo "=== end ci-shell ==="
    } | tee /var/log/moalgebry-ci-shell.txt
    # The harness opens the menu after this block, and an error raised by that
    # click is what tells ArcMenu's own failure apart from a key that never
    # reached the session. Read the shell's log again once the run has clicked.
    sleep 300
    {
        echo "=== ci-shell-late ==="
        echo "overlay-key: $(timeout 20 runuser -u "$account" -- dbus-run-session -- gsettings get org.gnome.mutter overlay-key 2>&1 | tr '\n' ' ')"
        echo "arcmenu owns its bus name: $(timeout 20 runuser -u "$account" -- env XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=$bus busctl --user list 2>/dev/null | grep -c ArcMenu)"
        timeout 25 journalctl -b -u gnome-shell -o cat --no-pager 2>&1 | tail -60
        echo "=== end ci-shell-late ==="
    } | tee /var/log/moalgebry-ci-shell-late.txt
) &

# Test-only. Reports two separate things on the serial console, because they
# answer two different questions and only one of them is about the boot.
#
# First the boot itself: which machine booted, from which disk, and the boot split
# a person experiences. Then the session: a greeter is not a desktop, so this waits
# for an active x11 or wayland session belonging to the account the installer
# created, and reports its type and that account's groups. A greeter session is
# named as such and does not count.
# Keep report I/O separate from the serial console and its getty in install CI.
# Other image tests do not have the virtio port; keep their previous output.
report=/dev/virtio-ports/org.moalgebry.ci.report
modprobe virtio_console 2>/dev/null || true
for i in 1 2 3 4 5 6; do
    [ ! -c "$report" ] || break
    sleep 2
done
if [ -c "$report" ]; then
    exec >"$report" 2>&1
else
    exec >>/dev/ttyS0 2>&1
fi
state=$(systemctl show -p SystemState --value 2>/dev/null)
echo "=== ci-bootreport ==="
echo "hostname: $(cat /etc/hostname 2>/dev/null)"
echo "root: $(findmnt -rno SOURCE,FSTYPE / 2>/dev/null)"
echo "kernel: $(uname -r)"
# What the screen during boot is made of. The kernel command line decides whether
# Plymouth draws a splash at all, the theme decides what it draws, and the boot
# loader's own timeout decides how long its menu sits there. These are facts about
# the installed system, so they are reported by the installed system.
echo "kernel command line: $(cat /proc/cmdline 2>/dev/null)"
echo "plymouth themes: $(ls /usr/share/plymouth/themes 2>/dev/null | tr '\n' ' ')"
echo "plymouth default theme: $(plymouth-set-default-theme 2>&1 | head -1)"
echo "grub timeout: $(grep -E '^GRUB_(TIMEOUT|TIMEOUT_STYLE|RECORDFAIL)' /etc/default/grub 2>/dev/null | tr '\n' ' ')"
echo "grub drop-in: $(cat /etc/default/grub.d/50-moalgebry.cfg 2>/dev/null | grep -v '^#' | tr '\n' ' ')"
echo "grub.cfg theme lines: $(grep -c 'themes/moalgebry/theme.txt' /boot/grub/grub.cfg 2>/dev/null)"
echo "grub.cfg timeout: $(grep -E '^[[:space:]]*set timeout' /boot/grub/grub.cfg 2>/dev/null | tr '\n' ' ')"
echo "initrd plymouth entries: $(lsinitrd /boot/initrd.img-$(uname -r) 2>/dev/null | grep -c plymouth)"
echo "initrd moalgebry theme entries: $(lsinitrd /boot/initrd.img-$(uname -r) 2>/dev/null | grep -c 'themes/moalgebry')"
echo "plymouth plugins: $(ls /usr/lib/x86_64-linux-gnu/plymouth/*.so 2>/dev/null | xargs -r -n1 basename | tr '\n' ' ')"
echo "plymouthd config: $(grep -v '^#' /etc/plymouth/plymouthd.conf 2>/dev/null | tr '\n' ' ')"
echo "grub fonts: $(ls /boot/grub/fonts 2>/dev/null | tr '\n' ' ')"
echo "grub theme files: $(ls /boot/grub/themes/moalgebry 2>/dev/null | wc -l) files"
echo "grub theme line: $(grep -m2 'set theme' /boot/grub/grub.cfg 2>/dev/null | tr '\n' '|')"
echo "grub loadfont: $(grep -c loadfont /boot/grub/grub.cfg 2>/dev/null)"
echo "os-prober now: $(os-prober 2>&1 | tr '\n' '|' | head -c 600)"
echo "disks now: $(lsblk -rno NAME,SIZE,FSTYPE,LABEL 2>/dev/null | tr '\n' '|')"
# The two facts that decide whether this is a graphical system at all. A text login
# prompt on the serial console appears on a graphical system too, because console=
# puts one there, so the prompt says nothing either way and these do.
echo "default target: $(systemctl get-default 2>/dev/null)"
echo "gdm enabled: $(systemctl is-enabled gdm.service 2>/dev/null || echo unknown)"
echo "gdm active now: $(systemctl is-active gdm.service 2>/dev/null)"
echo "graphical target now: $(systemctl is-active graphical.target 2>/dev/null)"
echo "system state: ${state:-unknown}"
# The settings package this image is carrying, printed where the harness reads it:
# a theme run compares it with the version the branch builds and fails when the
# image is carrying another one, so a green run cannot be a run of older code.
echo "settings package: $(dpkg-query -W -f='${Version}' moalgebry-settings 2>/dev/null || echo missing)"
# The package state, reported by the installed system itself. The harness fails the
# run when this is not empty: a package left unconfigured after the install is a
# defect in the install, not a line to read and move past.
echo "dpkg audit: $(dpkg --audit 2>&1 | tr '\n' '|' | head -c 1000)"
echo "--- uptime at report ---"
cat /proc/uptime
echo "=== end ci-bootreport ==="

account=$(awk -F: '$3 >= 1000 && $3 < 65534 {print $1; exit}' /etc/passwd)
echo "waiting for a session for: ${account:-no account with uid 1000 or more}"
tries=0
greeter_seen=""
measured=""
session_seen=""
while [ "$tries" -lt 180 ]; do
    # The system manager records the startup split only when its startup jobs
    # have finished. A desktop can be usable before this happens.
    if [ -z "$measured" ] && timeout 6 systemctl is-active --quiet graphical.target &&
       split=$(timeout 6 systemd-analyze time 2>&1) &&
       printf '%s\n' "$split" | grep -q '^Startup finished' &&
       blame=$(timeout 10 systemd-analyze blame 2>&1) &&
       chain=$(timeout 10 systemd-analyze critical-chain graphical.target 2>&1); then
        echo "=== ci-boot-timing ==="
        if dpkg-query -W -f='${Status}' kdump-tools 2>/dev/null | grep -qx 'install ok installed'; then
            echo "kdump package: installed"
        else
            echo "kdump package: absent"
        fi
        printf 'apparmor kernel: %s\n' "$(cat /sys/module/apparmor/parameters/enabled 2>/dev/null || true)"
        printf 'apparmor service: %s\n' "$(systemctl is-active apparmor.service 2>&1 || true)"
        if [ -r /run/moalgebry-ci-benchmark ]; then
            printf 'variant: %s\n' "$(cat /run/moalgebry-ci-benchmark)"
            printf 'kdump enabled: %s\n' "$(systemctl is-enabled kdump-tools.service 2>&1 || true)"
            printf 'kdump active: %s\n' "$(systemctl is-active kdump-tools.service 2>&1 || true)"
        fi
        printf '%s\n' "$split"
        echo "--- blame (longest 10) ---"
        printf '%s\n' "$blame" | head -10
        echo "--- critical chain (graphical.target) ---"
        printf '%s\n' "$chain"
        # The unit facts behind each boot change, printed once: what the unit is,
        # what it depends on, and what depends on it. A change to a unit without
        # this is a change made blind.
        echo "--- unit facts ---"
        for unit in plymouth-quit-wait.service plymouth-quit.service snapd.seeded.service ldconfig.service apparmor.service; do
            printf '%s: enabled=%s active=%s\n' "$unit" \
                "$(systemctl is-enabled "$unit" 2>&1 || true)" \
                "$(systemctl is-active "$unit" 2>&1 || true)"
            printf '  wants: %s\n' "$(systemctl show -p WantedBy -p RequiredBy --value "$unit" 2>/dev/null | tr '\n' ' ')"
            printf '  after: %s\n' "$(systemctl show -p After --value "$unit" 2>/dev/null | tr ' ' '\n' | grep -E 'multi-user|graphical|plymouth|basic' | tr '\n' ' ')"
            printf '  before: %s\n' "$(systemctl show -p Before --value "$unit" 2>/dev/null | tr ' ' '\n' | grep -E 'multi-user|graphical|plymouth|basic' | tr '\n' ' ')"
        done
        echo "--- end unit facts ---"
        # Why ldconfig.service did or did not run: the build records /etc as up to
        # date, so the first boot should find nothing to rebuild. "skipped" is the
        # condition being false; "success" means it ran anyway.
        printf 'ldconfig.service condition: %s\n' \
            "$(systemctl show -p ConditionResult --value ldconfig.service 2>/dev/null)"
        printf 'etc marker: %s\n' \
            "$(stat -c '%y' /etc/.updated 2>/dev/null || echo missing)"
        # What the next boot will pay for snap seeding. Seeding happens once in the
        # life of an installed system, so the number that matters to a person is the
        # cost of the wait once it is already done: timed here directly instead of
        # assuming it is zero.
        echo "--- snapd seed ---"
        if [ -f /var/lib/snapd/seed/.done ]; then
            echo "seed done file: yes"
        else
            echo "seed done file: no"
        fi
        seed_start=$(systemctl show -p ExecMainStartTimestampMonotonic --value snapd.seeded.service 2>/dev/null || true)
        seed_end=$(systemctl show -p ExecMainExitTimestampMonotonic --value snapd.seeded.service 2>/dev/null || true)
        if [ -n "$seed_start" ] && [ -n "$seed_end" ] && [ "$seed_end" -gt "$seed_start" ] 2>/dev/null; then
            echo "seed wait this boot: $(( (seed_end - seed_start) / 1000 ))ms"
        else
            echo "seed wait this boot: unknown"
        fi
        seed_now_start=$(date +%s%N)
        timeout 30 snap wait system seed.loaded >/dev/null 2>&1 || true
        seed_now_end=$(date +%s%N)
        echo "seed wait when already seeded: $(( (seed_now_end - seed_now_start) / 1000000 ))ms"
        echo "--- end snapd seed ---"
        # The device units that take longest, with the facts needed to judge them:
        # what the device is, when it appeared, and which units wait on it. A device
        # unit is ready when udev has processed it, so the name, the filesystem and
        # the sysfs path decide whether the wait is about this disk, the swap
        # partition or the virtual hardware it sits on.
        echo "--- device triage ---"
        echo "block devices: $(lsblk -rno NAME,SIZE,FSTYPE,LABEL,PARTLABEL 2>/dev/null | tr '\n' '|' | head -c 400)"
        for dev_unit in dev-vda3.device dev-vda2.device dev-rfkill.device; do
            printf '%s: sysfs=%s active_enter=%s\n' "$dev_unit" \
                "$(systemctl show -p SysfsPath --value "$dev_unit" 2>/dev/null)" \
                "$(systemctl show -p ActiveEnterTimestampMonotonic --value "$dev_unit" 2>/dev/null)"
            printf '  wanted_by: %s\n' "$(systemctl show -p WantedBy -p RequiredBy --value "$dev_unit" 2>/dev/null | tr '\n' ' ')"
        done
        echo "critical chain for dev-vda3.device:"
        timeout 15 systemd-analyze critical-chain dev-vda3.device 2>&1 | sed 's/^/  /' | head -12
        echo "--- end device triage ---"
        # Whether the shipped policy cache is the one this kernel reads, or whether
        # the parser compiles the policy again on every boot. apparmor.service is on
        # the critical path, so this decides whether its seconds are a compile or a
        # kernel load. Print only: nothing here changes the policy or the unit.
        echo "--- apparmor facts ---"
        echo "cache dir the parser would use: $(timeout 15 apparmor_parser --print-cache-dir 2>&1 | tail -1)"
        echo "cache dirs shipped: $(ls /etc/apparmor.d/cache 2>/dev/null | tr '\n' ' ')"
        echo "cache files shipped: $(find /etc/apparmor.d/cache -type f 2>/dev/null | wc -l)"
        echo "profiles loaded: $(timeout 15 aa-status --profiled 2>/dev/null || echo unknown)"
        echo "parser.conf: $(grep -vE '^#|^$' /etc/apparmor/parser.conf 2>/dev/null | tr '\n' ' ')"
        timeout 15 systemctl cat apparmor.service 2>&1 | head -22 | sed 's/^/  /'
        timeout 15 systemctl status apparmor.service --no-pager 2>&1 | head -10 | sed 's/^/  /'
        timeout 20 journalctl -u apparmor.service -b --no-pager 2>&1 | tail -20 | sed 's/^/  /'
        echo "--- end apparmor facts ---"
        # Whether our own archive is one of the origins unattended-upgrades will
        # install from. Read from the merged apt configuration and from
        # unattended-upgrades itself, not from the file this build wrote, so an
        # Ubuntu package that overrode it would show here.
        echo "--- unattended upgrade origins ---"
        apt-config dump 2>/dev/null | grep -i 'Allowed-Origins' | sed 's/^/  /'
        timeout 60 unattended-upgrade --dry-run -d 2>&1 | grep -iE 'allowed origins|Packages that will be upgraded|No packages found' | head -10 | sed 's/^/  /'
        echo "--- end unattended upgrade origins ---"
        echo "=== end ci-boot-timing ==="
        measured=yes
    fi
    [ -z "$session_seen" ] || [ -z "$measured" ] || exit 0
    if [ -z "$session_seen" ]; then
        sessions=$(timeout 6 loginctl list-sessions --no-legend 2>/dev/null) || sessions=""
        for id in $(printf '%s\n' "$sessions" | awk 'NF {print $1}'); do
            info=$(timeout 6 loginctl show-session "$id" -p Type -p Name -p Active -p Seat -p Class 2>/dev/null) || continue
            type=$(printf '%s\n' "$info" | sed -n 's/^Type=//p')
            name=$(printf '%s\n' "$info" | sed -n 's/^Name=//p')
            seat=$(printf '%s\n' "$info" | sed -n 's/^Seat=//p')
            case "$type" in x11|wayland) ;; *) continue ;; esac
            [ "$seat" = seat0 ] || continue
            printf '%s\n' "$info" | grep -qx Active=yes || continue
            if [ -z "$account" ] || [ "$name" != "$account" ]; then
                if [ "$greeter_seen" != "$name" ]; then
                    echo "session without the installed account: user=$name type=$type"
                    greeter_seen="$name"
                fi
                continue
            fi
            printf '%s\n' "$info" | grep -qx Class=user || continue
            echo "=== ci-zram ==="
            printf 'zram configured: %s\n' "$(grep '^PERCENT=' /etc/default/zramswap 2>/dev/null || true)"
            printf 'zram service: %s\n' "$(systemctl is-active zramswap.service 2>/dev/null || true)"
            awk 'NR > 1 && $1 ~ /^\/dev\/zram/ {print "zram swap KiB: " $3}' /proc/swaps
            echo "=== end ci-zram ==="
            echo "=== ci-session ==="
            echo "graphical target: $(systemctl is-active graphical.target 2>/dev/null)"
            echo "gdm: $(systemctl is-active gdm.service 2>/dev/null)"
            echo "user: $name"
            echo "type: $type"
            echo "seat: $seat"
            echo "groups: $(id -nG "$name" 2>/dev/null)"
            if id -nG "$name" 2>/dev/null | tr ' ' '\n' | grep -qx sudo; then
                echo "sudo: yes"
            else
                echo "sudo: no"
            fi
            echo "desktop: yes"
            echo "=== end ci-session ==="
            # The fingerprint line in PAM, read off the installed machine itself. The
            # image writes it in one place and the autoconfig owns the same marked block
            # (commit 212f9b8); what this proves is what actually landed in the file a
            # login reads, and that the password line is still ahead of it. It is not a
            # fingerprint test: the machine has no reader.
            echo "=== ci-pam ==="
            # common-auth is the file the block is written into; gdm-password pulls it in
            # with @include, so reading gdm-password alone answers nothing (run
            # 52734095387 read it and found no line, while the line lives one include
            # away). Both files are printed, and the counts come from common-auth.
            for pam_path in /etc/pam.d/common-auth /etc/pam.d/gdm-password; do
                if [ -r "$pam_path" ]; then
                    echo "file: $pam_path present"
                    echo "$pam_path marked-block-lines: $(grep -c 'moalgebry-biometric' "$pam_path" 2>/dev/null || true)"
                    echo "$pam_path fingerprint-lines: $(grep -c 'pam_fprintd' "$pam_path" 2>/dev/null || true)"
                    echo "$pam_path pam_unix-line: $(grep -n 'pam_unix' "$pam_path" 2>/dev/null | head -1)"
                    echo "$pam_path first-fprintd-line: $(grep -n 'pam_fprintd' "$pam_path" 2>/dev/null | head -1)"
                else
                    echo "file: $pam_path MISSING"
                fi
            done
            if [ -r /etc/pam.d/common-auth ]; then
                echo "--- common-auth ---"
                cat /etc/pam.d/common-auth
                echo "--- end common-auth ---"
            fi
            if [ -r /etc/pam.d/gdm-password ]; then
                echo "--- gdm-password ---"
                cat /etc/pam.d/gdm-password
                echo "--- end gdm-password ---"
            fi
            echo "=== end ci-pam ==="
            # Which language the installed machine actually runs in, from every place
            # that decides it. The frame of 26 December showed an Arabic window over a
            # panel whose clock read "Sat Dec 26", so the session and the program
            # disagree somewhere; these lines say where, instead of inferring it from
            # one window.
            echo "=== ci-locale ==="
            locale_uid=$(id -u "$name" 2>/dev/null)
            echo "etc default locale: $(grep -vE '^#|^$' /etc/default/locale 2>&1 | tr '\n' '|')"
            # Calamares' localecfg writes this one too, and a change made to only one of
            # the two files is a change the other can undo.
            echo "etc locale.conf: $(grep -vE '^#|^$' /etc/locale.conf 2>&1 | tr '\n' '|')"
            echo "localectl: $(localectl status 2>&1 | tr '\n' '|')"
            echo "locale -a (ar and en): $(locale -a 2>/dev/null | grep -iE '^(ar|en)' | tr '\n' ' ')"
            echo "accounts service: $(grep -E '^(Language|Locale|XSession|Session)=' "/var/lib/AccountsService/users/$name" 2>&1 | tr '\n' ' ')"
            echo "user env: $(runuser -u "$name" -- env 2>/dev/null | grep -E '^(LANG|LANGUAGE|LC_[A-Z]+)=' | tr '\n' ' ')"
            for shellpid in $(pgrep -u "$locale_uid" -x gnome-shell 2>/dev/null | head -1); do
                echo "shell env: $(tr '\0' '\n' < /proc/$shellpid/environ 2>/dev/null | grep -E '^(LANG|LANGUAGE|LC_[A-Z]+)=' | tr '\n' ' ')"
            done
            for welcome_pid in $(pgrep -f 'moalgebry-welcome' 2>/dev/null); do
                echo "welcome env: $(tr '\0' '\n' < /proc/$welcome_pid/environ 2>/dev/null | grep -E '^(LANG|LANGUAGE|LC_[A-Z]+)=' | tr '\n' ' ')"
            done
            echo "region key: $(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$locale_uid DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$locale_uid/bus" timeout 20 dconf read /system/locale/region 2>&1)"
            echo "clock format key: $(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$locale_uid DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$locale_uid/bus" timeout 20 dconf read /org/gnome/desktop/interface/clock-format 2>&1)"
            echo "clock show date: $(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$locale_uid DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$locale_uid/bus" timeout 20 dconf read /org/gnome/desktop/interface/clock-show-date 2>&1)"
            echo "formats key: $(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$locale_uid DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$locale_uid/bus" timeout 20 dconf read /org/gnome/desktop/interface/clock-show-weekday 2>&1)"
            echo "=== end ci-locale ==="
            # What the panel carries and what the image actually ships. The pinned
            # list is written from the image's own build, and a name that does not
            # resolve is an icon that opens nothing, which is what the one Firefox
            # entry was on a machine whose browser is Brave.
            echo "=== ci-apps ==="
            for entry in moalgebry-settings org.gnome.Software brave-browser org.gnome.Ptyxis org.gnome.Nautilus; do
                if [ -f "/usr/share/applications/$entry.desktop" ]; then
                    echo "pinned $entry.desktop: present, $(sed -n 's/^Name=//p' "/usr/share/applications/$entry.desktop" | head -1)"
                else
                    echo "pinned $entry.desktop: MISSING"
                fi
            done
            echo "favorite-apps: $(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$locale_uid DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$locale_uid/bus" timeout 20 gsettings get org.gnome.shell favorite-apps 2>&1)"
            echo "input sources: $(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$locale_uid DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$locale_uid/bus" timeout 20 gsettings get org.gnome.desktop.input-sources sources 2>&1)"
            echo "xkb options: $(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$locale_uid DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$locale_uid/bus" timeout 20 gsettings get org.gnome.desktop.input-sources xkb-options 2>&1)"
            echo "switch-input-source: $(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$locale_uid DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$locale_uid/bus" timeout 20 gsettings get org.gnome.desktop.wm.keybindings switch-input-source 2>&1)"
            # Which terminal Ctrl+Alt+T opens, and whether the second one is gone: the
            # keybinding runs xdg-terminal-exec, so the answer is in its Ubuntu list.
            echo "terminal key: $(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$locale_uid DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$locale_uid/bus" timeout 20 gsettings get org.gnome.settings-daemon.plugins.media-keys terminal 2>&1)"
            echo "xdg-terminal-exec: $(ls -1 /usr/bin/xdg-terminal-exec 2>&1)"
            echo "default terminal: $(grep -h . /usr/share/xdg-terminal-exec/ubuntu-xdg-terminals.list 2>&1 | tr '\n' ' ')"
            echo "gnome-terminal installed: $(dpkg -s gnome-terminal >/dev/null 2>&1 && echo yes || echo no)"
            # Whether the installer is offered here: 1 on an installed system, 0 in the
            # live session, where it has to stay.
            echo "installer entry hidden: $(grep -c '^NoDisplay=true' /usr/share/applications/calamares.desktop 2>/dev/null || echo 0)"
            # The three programs decided one by one: installed or not, and whether the
            # grid still shows them.
            for program in update-manager gnome-software software-properties-gtk discover sysprof org.gnome.Sysprof net.nokyan.Resources; do
                printf 'program %s: installed=%s hidden=%s\n' "$program" \
                    "$(dpkg -s "$program" >/dev/null 2>&1 && echo yes || echo no)" \
                    "$(grep -qs '^NoDisplay=true' "/usr/share/applications/$program.desktop" && echo yes || echo no)"
            done
            echo "installer entries: $(ls -1 /usr/share/applications/*alamares* /etc/xdg/autostart/*alamares* /usr/share/applications/*install* 2>/dev/null | tr '\n' ' ')"
            echo "applications in the grid: $(ls -1 /usr/share/applications/*.desktop 2>/dev/null | wc -l)"
            for entry in /usr/share/applications/*.desktop; do
                [ -f "$entry" ] || continue
                printf '  %s | %s | %s\n' "$(basename "$entry")" \
                    "$(sed -n 's/^Name=//p' "$entry" | head -1)" \
                    "$(sed -n 's/^NoDisplay=true/NoDisplay=true/p' "$entry" | head -1)"
            done
            echo "=== end ci-apps ==="
            # Why the first-run window is, or is not, on the screen. The run of
            # 25 December proved the login and waited fifteen minutes on a desktop
            # with no window on it, and a frame alone cannot say whether the entry
            # was missing, the program declined to start, or it started and never
            # drew: three different defects. Each is read here and printed only -
            # nothing is launched into the session, so this cannot put a window on
            # the screen the harness is watching.
            echo "=== ci-welcome ==="
            echo "autostart entry: $(ls -l /etc/xdg/autostart/moalgebry-welcome.desktop 2>&1)"
            echo "autostart content: $(tr '\n' '|' < /etc/xdg/autostart/moalgebry-welcome.desktop 2>/dev/null)"
            echo "user autostart dir: $(ls -1 "/home/$name/.config/autostart" 2>&1 | tr '\n' ' ')"
            echo "binary: $(ls -l /usr/local/bin/moalgebry-welcome /usr/libexec/moalgebry-welcome 2>&1 | tr '\n' ' ')"
            echo "done flag: $(ls -l "/home/$name/.config/moalgebry/welcome-done" 2>&1)"
            echo "live marker in cmdline: $(tr ' ' '\n' < /proc/cmdline | grep -c '^rd.moalgebry.live=1$')"
            echo "gtk modules: $(runuser -u "$name" -- python3 -c 'import gi; gi.require_version("Gtk","4.0"); gi.require_version("Adw","1"); from gi.repository import Gtk, Adw; print("gtk4+adw ok")' 2>&1 | tail -3 | tr '\n' ' ')"
            # Whether each program a frame is about is a libadwaita one: it decides what
            # that frame proves about GTK4 themes.
            echo "settings links libadwaita: $(ldd "$(command -v moalgebry-settings 2>/dev/null)" 2>/dev/null | grep -c libadwaita)"
            echo "files links libadwaita: $(ldd "$(command -v nautilus 2>/dev/null)" 2>/dev/null | grep -c libadwaita)"
            # How long a bare GTK and libadwaita import takes in this session, with
            # nothing of ours in the way. The first-run window's own imports took 42
            # seconds on 26 December, and these are the numbers that say whether that is
            # the machine or the program.
            welcome_uid=$(id -u "$name" 2>/dev/null)
            bare_start=$(date +%s.%N)
            bare_out=$(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$welcome_uid \
                WAYLAND_DISPLAY=wayland-0 XDG_SESSION_TYPE=wayland timeout 180 python3 -c \
                'import gi; gi.require_version("Gtk","4.0"); gi.require_version("Adw","1"); from gi.repository import Gtk, Adw' 2>&1 | tr '\n' ' ')
            bare_end=$(date +%s.%N)
            echo "bare gtk+adw import: $(awk -v a="$bare_start" -v b="$bare_end" 'BEGIN{printf "%.2f s", b-a}') ${bare_out}"
            bare_start=$(date +%s.%N)
            bare_out=$(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$welcome_uid \
                WAYLAND_DISPLAY=wayland-0 XDG_SESSION_TYPE=wayland GDK_DEBUG=no-portals ADW_DISABLE_PORTAL=1 \
                timeout 180 python3 -c \
                'import gi; gi.require_version("Gtk","4.0"); gi.require_version("Adw","1"); from gi.repository import Gtk, Adw' 2>&1 | tr '\n' ' ')
            bare_end=$(date +%s.%N)
            echo "bare gtk+adw import with our env: $(awk -v a="$bare_start" -v b="$bare_end" 'BEGIN{printf "%.2f s", b-a}') ${bare_out}"
            # Each of the two measured a second time, warm, in the same session: the
            # run of 26 December measured 2.94 s bare and 44.27 s with our own
            # environment on the installed machine, and 29.73 s against 20.75 s in the
            # live session, which cannot both be the cost of an import. Two numbers
            # from one session say whether the first was the cold start.
            bare_start=$(date +%s.%N)
            bare_out=$(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$welcome_uid \
                WAYLAND_DISPLAY=wayland-0 XDG_SESSION_TYPE=wayland timeout 180 python3 -c \
                'import gi; gi.require_version("Gtk","4.0"); gi.require_version("Adw","1"); from gi.repository import Gtk, Adw' 2>&1 | tr '\n' ' ')
            bare_end=$(date +%s.%N)
            echo "bare gtk+adw import, second: $(awk -v a="$bare_start" -v b="$bare_end" 'BEGIN{printf "%.2f s", b-a}') ${bare_out}"
            bare_start=$(date +%s.%N)
            bare_out=$(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$welcome_uid \
                WAYLAND_DISPLAY=wayland-0 XDG_SESSION_TYPE=wayland GDK_DEBUG=no-portals ADW_DISABLE_PORTAL=1 \
                timeout 180 python3 -c \
                'import gi; gi.require_version("Gtk","4.0"); gi.require_version("Adw","1"); from gi.repository import Gtk, Adw' 2>&1 | tr '\n' ' ')
            bare_end=$(date +%s.%N)
            echo "bare gtk+adw import with our env, second: $(awk -v a="$bare_start" -v b="$bare_end" 'BEGIN{printf "%.2f s", b-a}') ${bare_out}"
            bare_start=$(date +%s.%N)
            bare_out=$(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$welcome_uid \
                WAYLAND_DISPLAY=wayland-0 XDG_SESSION_TYPE=wayland timeout 180 python3 -c \
                'src = open("/usr/libexec/moalgebry-welcome").read().split("def dump_note")[0]; exec(compile(src, "moalgebry-welcome", "exec"))' 2>&1 | tr '\n' ' ')
            bare_end=$(date +%s.%N)
            echo "our own module imports: $(awk -v a="$bare_start" -v b="$bare_end" 'BEGIN{printf "%.2f s", b-a}') ${bare_out}"
            echo "startup without a display: $(runuser -u "$name" -- env -u WAYLAND_DISPLAY -u DISPLAY timeout 25 /usr/libexec/moalgebry-welcome --autostart 2>&1 | tail -6 | tr '\n' ' ')"
            # The window is drawn by the program the session started, so a process
            # that is alive with no window is a different answer from one that is
            # gone. Sampled for a minute, because it arrives a little after the
            # desktop does.
            for pass_no in 1 2 3 4 5 6 7 8 9 10 11 12; do
                echo "process pass $pass_no: $(pgrep -af 'moalgebry-welcome' | tr '\n' '|')"
                sleep 5
            done
            echo "welcome journal:"
            timeout 20 journalctl -b --no-pager 2>/dev/null | grep -iE 'welcome|autostart' | tail -20 | sed 's/^/  /'
            # The journal above says the session started the program and that the
            # crash reporter saw its name. A crash report keeps the traceback, which
            # is the difference between a program that died and one that is running
            # with nothing drawn.
            echo "crash files:"
            ls -l /var/crash 2>&1 | sed 's/^/  /'
            # apport names the file after the executable path, with the slashes turned
            # into underscores: _usr_libexec_moalgebry-welcome.1001.crash. A glob on
            # the program name alone matched nothing and printed no traceback.
            for crash in /var/crash/*moalgebry-welcome*.crash; do
                [ -e "$crash" ] || continue
                echo "--- ${crash##*/} ---"
                grep -aE '^(ProblemType|Signal|ExecutablePath|ProcCmdline|Date|ApportVersion)' "$crash" 2>/dev/null | cut -c1-300 | sed 's/^/  /'
                # The traceback is the point of reading the file, and it runs over many
                # lines: a grep for the field name alone printed the header and nothing
                # that says what went wrong.
                echo "  traceback:"
                sed -n '/^Traceback:/,/^[A-Z][A-Za-z]*: *$/p' "$crash" 2>/dev/null | head -40 | cut -c1-300 | sed 's/^/    /'
            done
            # What the running program is waiting on: the environment says which
            # display the session gave it, and wchan says whether it is blocked in
            # the kernel or spinning in its own code.
            for pid in $(pgrep -f 'moalgebry-welcome' 2>/dev/null); do
                echo "--- pid $pid ---"
                echo "  cmdline: $(tr '\0' ' ' < /proc/$pid/cmdline 2>/dev/null)"
                echo "  display env: $(tr '\0' '\n' < /proc/$pid/environ 2>/dev/null | grep -E '^(DISPLAY|WAYLAND_DISPLAY|XDG_SESSION_TYPE|XDG_RUNTIME_DIR|GDK_BACKEND|HOME)=' | tr '\n' ' ')"
                echo "  state: $(awk '/^State:/{print $2, $3}' /proc/$pid/status 2>/dev/null) wchan: $(cat /proc/$pid/wchan 2>/dev/null)"
                echo "  threads: $(ls /proc/$pid/task 2>/dev/null | wc -l) fds: $(ls /proc/$pid/fd 2>/dev/null | wc -l)"
                echo "  fds by kind: $(ls -l /proc/$pid/fd 2>/dev/null | awk '{print $NF}' | grep -oE 'socket|pipe|/run/user/[^ ]*wayland[^ ]*|/dev/dri/[^ ]*' | sort | uniq -c | tr '\n' ' ')"
                echo "  open files:"
                ls -l /proc/$pid/fd 2>/dev/null | awk 'NR>1 {print "   ", $NF}' | head -20
                echo "  thread states:"
                for tid in $(ls /proc/$pid/task 2>/dev/null); do
                    echo "    $tid $(awk '/^Name:/{n=$2} /^State:/{s=$2} END{print n, s}' /proc/$pid/task/$tid/status 2>/dev/null) wchan=$(cat /proc/$pid/task/$tid/wchan 2>/dev/null)"
                done
            done
            # What the process was doing while the frame showed no window. The stacks
            # come from faulthandler inside the program, which a CI build turns on
            # through the autostart entry; a shipped image has no such handler. Two
            # reads of the CPU ticks, two seconds apart, say whether the main thread is
            # spinning or waiting, which a single state sample cannot.
            for pid in $(pgrep -f 'moalgebry-welcome' 2>/dev/null); do
                echo "--- stacks $pid ---"
                ticks0=$(awk '{print $14+$15}' /proc/$pid/stat 2>/dev/null)
                if kill -USR1 "$pid" 2>/dev/null; then
                    echo "  sent SIGUSR1"
                else
                    echo "  SIGUSR1 was refused"
                fi
                sleep 2
                ticks1=$(awk '{print $14+$15}' /proc/$pid/stat 2>/dev/null)
                echo "  cpu ticks over 2s: ${ticks0:-?} -> ${ticks1:-?}"
                kill -USR1 "$pid" 2>/dev/null
                sleep 1
                echo "  main thread state: $(awk '/^State:/{print $2}' /proc/$pid/status 2>/dev/null)"
            done
            echo "welcome app journal:"
            timeout 20 journalctl -b --no-pager 2>/dev/null | grep -iE 'moalgebry-welcome|Traceback|Gtk-WARNING|Gtk-CRITICAL|portal settings|^.*python3' | tail -120 | sed 's/^/  /'
            echo "=== end ci-welcome ==="
            # The desktop portal is what the session's own programs ask for settings,
            # the camera, the microphone and file access. On the installed system of
            # 25 December it did not answer at all - both of our window's calls to it
            # timed out - and a session whose portal is dead is broken well beyond one
            # window. Read whether it is installed, enabled, running, and what it said.
            echo "=== ci-portal ==="
            uid=$(id -u "$name" 2>/dev/null)
            echo "packages: $(dpkg-query -W -f='${Package} ${Version}\n' xdg-desktop-portal xdg-desktop-portal-gnome xdg-desktop-portal-gtk 2>&1 | tr '\n' ' ')"
            echo "user units shipped: $(ls -1 /usr/lib/systemd/user/ 2>/dev/null | grep -i portal | tr '\n' ' ')"
            echo "user units enabled: $(ls -1 "/home/$name/.config/systemd/user" 2>/dev/null | grep -i portal | tr '\n' ' ')"
            echo "runtime dir: $(ls -ld "/run/user/$uid" 2>&1 | tr -s ' ')"
            echo "bus socket: $(ls -l "/run/user/$uid/bus" 2>&1)"
            echo "portal service: $(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$uid DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" timeout 20 systemctl --user is-active xdg-desktop-portal.service 2>&1)"
            echo "portal gnome service: $(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$uid DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" timeout 20 systemctl --user is-active xdg-desktop-portal-gnome.service 2>&1)"
            echo "portal names on the session bus: $(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$uid DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" timeout 20 busctl --user list 2>&1 | grep -i portal | awk '{print $1}' | tr '\n' ' ')"
            # Which desktop the session says it is, because the portal picks its
            # backend from it, and what the backend package ships. A session that
            # calls itself something the portal does not know falls back to the gtk
            # backend, which has no Settings implementation at all.
            for shellpid in $(pgrep -x gnome-shell 2>/dev/null | head -1); do
                echo "gnome-shell desktop env: $(tr '\0' '\n' < /proc/$shellpid/environ 2>/dev/null | grep -E '^(XDG_CURRENT_DESKTOP|XDG_SESSION_DESKTOP|DESKTOP_SESSION)=' | tr '\n' ' ')"
            done
            echo "session files: $(ls -1 /usr/share/wayland-sessions/ /usr/share/xsessions/ 2>&1 | tr '\n' ' ')"
            echo "session DesktopNames: $(grep -h '^DesktopNames=' /usr/share/wayland-sessions/*.desktop /usr/share/xsessions/*.desktop 2>/dev/null | tr '\n' ' ')"
            echo "portal definitions: $(ls -1 /usr/share/xdg-desktop-portal/portals/ 2>&1 | tr '\n' ' ')"
            echo "gnome.portal: $(tr '\n' '|' < /usr/share/xdg-desktop-portal/portals/gnome.portal 2>&1)"
            echo "versions: shell=$(dpkg-query -W -f='${Version}' gnome-shell 2>&1) backend=$(dpkg-query -W -f='${Version}' xdg-desktop-portal-gnome 2>&1) frontend=$(dpkg-query -W -f='${Version}' xdg-desktop-portal 2>&1)"
            # Whether the portal answers at all by the time this report runs, and how
            # long it takes: a client that gave up thirty seconds after the session
            # started proves nothing about a portal that became ready a minute later.
            # Timed by the shell, not by /usr/bin/time: that binary is not installed
            # here, and the line said so instead of giving the number the whole question
            # is about - how long a portal call takes.
            portal_start=$(date +%s%N)
            portal_answer=$(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$uid DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" timeout 40 gdbus call --session --dest org.freedesktop.portal.Desktop --object-path /org/freedesktop/portal/desktop --method org.freedesktop.DBus.Properties.Get org.freedesktop.portal.Settings version 2>&1 | tr '\n' ' ')
            portal_end=$(date +%s%N)
            echo "portal Settings call now: $(( (portal_end - portal_start) / 1000000 )) ms [$portal_answer]"
            registry_start=$(date +%s%N)
            registry_answer=$(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$uid DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" timeout 40 gdbus call --session --dest org.freedesktop.portal.Desktop --object-path /org/freedesktop/portal/desktop --method org.freedesktop.DBus.Properties.Get org.freedesktop.host.portal.Registry version 2>&1 | tr '\n' ' ')
            registry_end=$(date +%s%N)
            echo "portal host registry call now: $(( (registry_end - registry_start) / 1000000 )) ms [$registry_answer]"
            # Two service files for one name is how a D-Bus activation ends up waiting
            # instead of starting: the shell owns org.gnome.Settings.GlobalShortcutsProvider,
            # and a second .service file for it makes the activation ambiguous.
            echo "global shortcuts service files: $(ls -l /usr/share/dbus-1/services/ 2>/dev/null | grep -i shortcut | tr '\n' ' ')"
            echo "which package ships it: $(dpkg -S org.gnome.Settings.GlobalShortcutsProvider 2>&1 | tr '\n' ' ')"
            echo "shell owns the name: $(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$uid DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" timeout 20 busctl --user list 2>&1 | grep -ci 'GlobalShortcuts')"
            # The keys say what was asked for; the shell says what it actually
            # loaded. A control run that disables an extension has to be read from
            # the shell's own list, or the run proves nothing about that extension.
            echo "extensions the installed shell loaded: $(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$uid DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" timeout 30 gnome-extensions list --enabled 2>&1 | tr '\n' ' ')"
            echo "enabled-extensions key: $(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$uid DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" timeout 20 dconf read /org/gnome/shell/enabled-extensions 2>&1)"
            echo "disabled-extensions key: $(runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$uid DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" timeout 20 dconf read /org/gnome/shell/disabled-extensions 2>&1)"
            echo "portal journal:"
            timeout 20 journalctl -b --no-pager 2>/dev/null | grep -iE 'portal' | tail -40 | sed 's/^/  /'
            echo "=== end ci-portal ==="
            # Why the portal backend takes the time it does. On the installed system of
            # 26 December xdg-desktop-portal-gnome took 51 seconds from Starting to
            # Started, and every program that needs the portal in the first minute of a
            # session waits or fails. The backend's own journal, the bus activation
            # lines around it and the shell's own start are printed together, so the
            # wait can be read instead of guessed. Print only.
            echo "=== ci-portal-timing ==="
            as_user() {
                runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$uid \
                    DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" "$@"
            }
            echo "backend timestamps: $(as_user timeout 20 systemctl --user show xdg-desktop-portal-gnome.service -p ActiveEnterTimestamp -p InactiveEnterTimestamp -p ExecMainStartTimestamp 2>&1 | tr '\n' ' ')"
            echo "frontend timestamps: $(as_user timeout 20 systemctl --user show xdg-desktop-portal.service -p ActiveEnterTimestamp -p ExecMainStartTimestamp 2>&1 | tr '\n' ' ')"
            echo "shell start: $(ps -o lstart=,etime= -p "$(pgrep -u "$uid" -x gnome-shell 2>/dev/null | head -1)" 2>&1 | tr -s ' ')"
            echo "session start: $(ps -o lstart=,etime= -p "$(pgrep -u "$uid" -x gnome-session-binary 2>/dev/null | head -1)" 2>&1 | tr -s ' ')"
            echo "user manager blame:"
            as_user timeout 30 systemd-analyze --user blame 2>&1 | head -12 | sed 's/^/  /'
            echo "portal units journal:"
            as_user timeout 20 journalctl --user -b --no-pager -o short-precise -u xdg-desktop-portal-gnome.service -u xdg-desktop-portal.service -u xdg-desktop-portal-gtk.service 2>&1 | tail -50 | sed 's/^/  /'
            echo "bus activation lines:"
            timeout 20 journalctl -b --no-pager -o short-precise 2>/dev/null | grep -E 'Activating service|Successfully activated service' | tail -30 | sed 's/^/  /'
            echo "=== end ci-portal-timing ==="
            # The deadlock, timed and then broken on purpose. The two samples say
            # whether the portal comes up late on its own or stays stuck for good; the
            # restart then says whether the ordering at login is the cause. Every sample
            # ends with a real client, because a service that reports "active" is not a
            # portal that answers, and the shell's own name is what the welcome window's
            # call waits on. Nothing here changes a shipped setting: the probe exists
            # only in a CI run that asks for it.
            if grep -qs '^MOALGEBRY_CI_PORTAL_PROBE=1$' /root/moalgebry-ci.env; then
                echo "=== ci-portal-probe ==="
                as_user() {
                    runuser -u "$name" -- env XDG_RUNTIME_DIR=/run/user/$uid \
                        DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" "$@"
                }
                portal_probe() {
                    echo "--- portal probe: $1"
                    echo "  frontend: $(as_user timeout 20 systemctl --user is-active xdg-desktop-portal.service 2>&1)"
                    echo "  backend: $(as_user timeout 20 systemctl --user is-active xdg-desktop-portal-gnome.service 2>&1)"
                    echo "  portal names on the bus: $(as_user timeout 20 busctl --user list 2>&1 | grep -ci portal)"
                    echo "  shortcuts name owned: $(as_user timeout 20 busctl --user list 2>&1 | grep -ci 'GlobalShortcuts')"
                    t0=$EPOCHREALTIME
                    settings_out=$(as_user timeout 45 gdbus call --session --dest org.freedesktop.portal.Desktop --object-path /org/freedesktop/portal/desktop --method org.freedesktop.DBus.Properties.Get org.freedesktop.portal.Settings version 2>&1 | tr '\n' ' ')
                    t1=$EPOCHREALTIME
                    echo "  settings call: ${settings_out} ($(awk -v a="$t0" -v b="$t1" 'BEGIN{printf "%.2f s", b-a}'))"
                    echo "  shell name introspection: $(as_user timeout 30 gdbus introspect --session --dest org.gnome.Settings.GlobalShortcutsProvider --object-path /org/gnome/Settings/GlobalShortcutsProvider 2>&1 | head -2 | tr '\n' ' ')"
                    echo "  gnome-extensions list --enabled: $(as_user timeout 30 gnome-extensions list --enabled 2>&1 | tr '\n' ' ')"
                }
                sleep 60
                portal_probe 'T+1min'
                sleep 240
                portal_probe 'T+5min'
                echo "restarting the portal frontend: $(as_user timeout 60 systemctl --user restart xdg-desktop-portal.service 2>&1)"
                sleep 15
                portal_probe 'after restart'
                echo "=== end ci-portal-probe ==="
            fi
            # What the shell did with our extensions, and what it said while doing
            # it. A run on the live image pressed Super and got GNOME's overview
            # instead of our Start menu, on an image whose packages were identical
            # to one where the menu opened: either arcmenu lost the race to load or
            # the shell refused it, and the journal is where that is written down.
            # Staged only for CI runs, so a shipped image never carries it.
            echo "=== ci-shell ==="
            echo "extensions in the image: $(ls -1 /usr/share/gnome-shell/extensions 2>/dev/null | tr '\n' ' ')"
            echo "enabled-extensions: $(timeout 20 runuser -u "$name" -- dbus-run-session -- gsettings get org.gnome.shell enabled-extensions 2>&1 | head -3 | tr '\n' ' ')"
            echo "disable-user-extensions: $(timeout 20 runuser -u "$name" -- dbus-run-session -- gsettings get org.gnome.shell disable-user-extensions 2>&1 | head -3 | tr '\n' ' ')"
            timeout 20 journalctl -b --no-pager 2>/dev/null \
                | grep -iE 'arcmenu|dash-to-panel|extension' | tail -20
            echo "=== end ci-shell ==="
            session_seen=yes
            break
        done
    fi
    tries=$((tries + 1))
    # A line a minute, so the console says whether this is still running. The run
    # before this one printed the greeter line and then nothing for the rest of its
    # window, and there was no way to tell a report that had been killed from a
    # report that was still waiting.
    if [ $((tries % 12)) -eq 0 ]; then
        echo "ci-bootreport polling: ${tries} passes; session=${session_seen:-pending}; timing=${measured:-pending}"
    fi
    sleep 5
done
if [ -z "$session_seen" ]; then
    echo "=== ci-session ==="
    echo "desktop: none"
    echo "=== end ci-session ==="
fi
[ -n "$measured" ] || echo "ci-boot-timing: no finished startup sample"
REPORT
chmod 0755 /usr/local/bin/moalgebry-ci-bootreport
cat > /etc/systemd/system/moalgebry-ci-bootreport.service <<'UNIT'
[Unit]
Description=Moalgebry CI boot report
# Ordered after multi-user, which is where this unit is pulled in. The first
# version said After=graphical.target while being wanted by multi-user.target,
# which is an ordering cycle; systemd breaks those by dropping a job, and the one
# it dropped was this one, so the report never ran and the installed system looked
# silent.
After=multi-user.target
Wants=multi-user.target

[Service]
# A diagnostic poll must not keep the system boot transaction open.
Type=exec
ExecStart=/usr/local/bin/moalgebry-ci-bootreport
StandardOutput=journal+console
StandardError=journal+console

[Install]
WantedBy=multi-user.target
UNIT
if grep -qsE '^MOALGEBRY_(CI_SHOWCASE|CI_INSTALL|CI_GREETER|STARTMENU)=1$' /root/moalgebry-ci.env; then
    # A symlink, not systemctl enable: this runs inside a chroot with no systemd
    # to ask, and enable failed there without a word - the unit was never enabled
    # on the installed system, its report never reached the serial console, and
    # the harness had no way to tell a booted disk from a blank screen.
    install -d /etc/systemd/system/multi-user.target.wants
    ln -sf /etc/systemd/system/moalgebry-ci-bootreport.service \
        /etc/systemd/system/multi-user.target.wants/moalgebry-ci-bootreport.service
    if [[ ! -L /etc/systemd/system/multi-user.target.wants/moalgebry-ci-bootreport.service ]]; then
        print_error "the CI boot report is not enabled: the installed system will not report"
        exit 1
    fi
    print_ok "enabled the CI boot report for the installed system"
else
    rm -f /etc/systemd/system/moalgebry-ci-bootreport.service /usr/local/bin/moalgebry-ci-bootreport
fi

# A run that photographs the settings window cannot rely on a keystroke reaching
# the session: on some boots no key arrives at all, and the shipped image has no
# console to type on either. For a CI build the window opens by itself at login, so
# the run waits for it instead of trying to start it. Staged only for CI runs.
if grep -qs '^MOALGEBRY_CI_SETTINGS=1$' /root/moalgebry-ci.env; then
    install -d -m 0755 /etc/xdg/autostart
    # Through the wrapper, so the run knows when the window was asked for and can
    # time the machine instead of guessing: the line it prints goes to the serial
    # console the run reads.
    install -m 0755 "$here_files/ci-open-settings" /usr/local/bin/moalgebry-ci-open-settings
    cat > /etc/xdg/autostart/moalgebry-ci-settings.desktop <<'AUTOSTART'
[Desktop Entry]
Type=Application
Name=Moalgebry settings (CI capture)
Comment=Opens the settings window at login so a run can photograph it without input
Exec=sudo -n /usr/local/bin/moalgebry-ci-open-settings
Terminal=false
X-GNOME-Autostart-enabled=true
NoDisplay=true
AUTOSTART
    chmod 0644 /etc/xdg/autostart/moalgebry-ci-settings.desktop
    print_ok "enabled the settings window at login for the CI capture"
fi

# A run that photographs the looks cannot rely on a keystroke reaching the session:
# five runs sent keys into this session and none arrived, in the Shell's run dialog
# or in a terminal, and the shipped image has no console to type on either. So for a
# CI build the session drives itself. An autostart script applies each look from
# inside the session with the same keys the settings window writes, photographs the
# screen with GNOME's own screenshot API, and announces each frame on the CI report
# channel - that announcement is what tells the harness to take the frame it judges.
# Staged only when the builder asks for the theme run, so a shipped image carries
# none of it.
if grep -qs '^MOALGEBRY_CI_THEME_LIVE=1$' /root/moalgebry-ci.env; then
    install -d -m 0755 /etc/xdg/autostart
    install -m 0755 "$here_files/ci-theme-shots" /usr/local/bin/moalgebry-ci-theme-shots
    # The pending check asks one question and takes no frames of looks: the session
    # script reads this file and runs the short path instead of the whole sequence.
    if grep -qs '^MOALGEBRY_CI_PENDING_CHECK=1$' /root/moalgebry-ci.env; then
        touch /etc/moalgebry-ci-pending-check
    fi
    if grep -qs '^MOALGEBRY_CI_WINDOW_CHECK=1$' /root/moalgebry-ci.env; then
        touch /etc/moalgebry-ci-window-check
    fi
    cat > /etc/xdg/autostart/moalgebry-ci-theme-shots.desktop <<'AUTOSTART'
[Desktop Entry]
Type=Application
Name=Moalgebry theme frames (CI)
Comment=Applies each look in the session and announces each frame on the CI report channel
Exec=sudo -n /usr/local/bin/moalgebry-ci-theme-shots
Terminal=false
X-GNOME-Autostart-enabled=true
NoDisplay=true
AUTOSTART
    chmod 0644 /etc/xdg/autostart/moalgebry-ci-theme-shots.desktop
    # The welcome window opens at login, comes back after it is killed, and sat over
    # frame three of run 52167622109. Killing it is a race; removing its autostart
    # entry for this run is not. A shipped image keeps it.
    rm -f /etc/xdg/autostart/moalgebry-welcome.desktop
    print_ok "enabled the theme frames in the session for the CI capture, without the welcome window"
else
    rm -f /etc/xdg/autostart/moalgebry-ci-theme-shots.desktop /usr/local/bin/moalgebry-ci-theme-shots
fi

if grep -qs '^MOALGEBRY_CI_SHOWCASE=1$' /root/moalgebry-ci.env; then
    install -m 0644 /dev/null /etc/moalgebry-showcase
fi
judge "Add the session report"

# The settings run installs a real AppImage and takes it off again, and what
# decides whether that happened is the installed disk, not a page that redrew
# itself. This prints the disk's own answer whenever it changes, so the run's log
# carries the before and the after. It is staged only when the builder asks for
# the settings run, so a shipped image never carries it.
if grep -qs '^MOALGEBRY_CI_SETTINGS=1$' /root/moalgebry-ci.env; then
    cat > /usr/local/bin/moalgebry-ci-appimage-state <<'STATE'
#!/bin/sh
# What is installed as an AppImage, as the disk sees it. Printed on change only,
# so the console reads as a history rather than as noise.
snapshot() {
    echo "dirs: $(ls -1 /opt/appimages 2>/dev/null | tr '\n' ' ')"
    if [ -f /var/lib/moalgebry-settings/appimages.json ]; then
        echo "registry: $(tr -d '\n' < /var/lib/moalgebry-settings/appimages.json)"
    else
        echo "registry: absent"
    fi
    echo "desktop entries: $(ls -1 /usr/share/applications 2>/dev/null | wc -l)"
    echo "libfuse2: $(dpkg-query -W -f='${Status}' libfuse2t64 2>/dev/null || dpkg-query -W -f='${Status}' libfuse2 2>/dev/null || echo missing)"
}
last=""
while :; do
    current=$(snapshot)
    if [ "$current" != "$last" ]; then
        echo "=== ci-appimage-state $(date -u +%H:%M:%SZ) ==="
        printf '%s\n' "$current"
        echo "=== end ci-appimage-state ==="
        last="$current"
    fi
    sleep 5
done
STATE
    chmod 0755 /usr/local/bin/moalgebry-ci-appimage-state
    cat > /etc/systemd/system/moalgebry-ci-appimage-state.service <<'UNIT'
[Unit]
Description=Moalgebry CI AppImage state
After=multi-user.target
Wants=multi-user.target

[Service]
Type=simple
ExecStart=/usr/local/bin/moalgebry-ci-appimage-state
StandardOutput=journal+console
StandardError=journal+console

[Install]
WantedBy=multi-user.target
UNIT
    install -d /etc/systemd/system/multi-user.target.wants
    ln -sf /etc/systemd/system/moalgebry-ci-appimage-state.service \
        /etc/systemd/system/multi-user.target.wants/moalgebry-ci-appimage-state.service
    if [[ ! -L /etc/systemd/system/multi-user.target.wants/moalgebry-ci-appimage-state.service ]]; then
        print_error "the CI AppImage state report is not enabled"
        exit 1
    fi
    print_ok "enabled the CI AppImage state report for the installed system"
else
    rm -f /etc/systemd/system/moalgebry-ci-appimage-state.service \
        /usr/local/bin/moalgebry-ci-appimage-state
fi
judge "Add the AppImage state report"
