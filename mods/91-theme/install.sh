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
    # Win10 and Win11 icon sets reproduce Microsoft's designs and have no licence
    # for us to give them away, so they are not installed and not published.
    # Fluent is the default; Flat is the second option, installed so it can be
    # picked without a download, and it inherits from Fluent rather than from
    # either Windows set.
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
vendored=(/root/packages/moalgebry-*.deb "$here"/packages/*.deb)

# moalgebry-desktop-defaults needs dconf-cli for its own postinst, and the base
# does not carry it. Both routes need it, so it comes first either way.
if ! command -v dconf >/dev/null 2>&1; then
    apt update
    apt install -y dconf-cli
fi

if [[ -n "${MOALGEBRY_REPO_URL:-}" ]]; then
    print_ok "Installing the theme packages from our own archive..."
    apt update
    apt install -y "${theme_packages[@]}"
    judge "Install the theme packages from the moalgebry archive"
    # Say where they came from, so the build log answers the question later.
    for pkg in "${theme_packages[@]}"; do
        origin=$(apt-cache policy "$pkg" | awk '/Installed:/{print $2}')
        printf '  %s %s\n' "$pkg" "$origin"
    done
elif [[ ${#vendored[@]} -gt 0 ]]; then
    print_warn "FALLING BACK TO THE COPIES IN THE TREE: the theme is NOT being installed from our archive in this build."
    # Dependency order is handled by dpkg's own unpack/configure pass: unpack
    # everything, then configure, so a package that names another in Depends is
    # satisfied regardless of filename order.
    dpkg --unpack "${vendored[@]}"
    dpkg --configure -a
    judge "Install the vendored theme packages"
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
if [[ -n "${MOALGEBRY_REPO_URL:-}" ]]; then
    print_ok "Installing $dtp_package from our own archive..."
    apt install -y "$dtp_package"
    judge "Install Dash to Panel from the moalgebry archive"
else
    shopt -s nullglob
    dtp_debs=(/root/packages/"${dtp_package}"_*.deb)
    if [[ ${#dtp_debs[@]} -gt 0 ]]; then
        print_ok "Installing $dtp_package from the packages in the tree..."
        dpkg -i "${dtp_debs[@]}"
        judge "Install Dash to Panel"
    else
        echo "FATAL: no $dtp_package package available" >&2
        exit 1
    fi
fi

# The accent override is a gschema override, and it only takes effect once it is
# compiled. The package's postinst does that, and this repeats it here because a
# chroot install can leave the compiled cache stale.
if command -v glib-compile-schemas >/dev/null 2>&1; then
    glib-compile-schemas /usr/share/glib-2.0/schemas || true
fi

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
cat > /etc/dconf/db/local.d/10-moalgebry-theme <<EOF
[org/gnome/desktop/interface]
gtk-theme='${MOALGEBRY_GTK_THEME:-Moalgebry}'
icon-theme='${MOALGEBRY_ICON_THEME:-Moalgebry-Fluent}'
cursor-theme='${MOALGEBRY_CURSOR_THEME:-Adwaita}'
color-scheme='${MOALGEBRY_COLOR_SCHEME:-prefer-dark}'

[org/gnome/shell]
# Ubuntu's own dock is on by default and would draw a second dock down the left
# edge next to our bottom bar. One dock, and it is ours.
disabled-extensions=['ubuntu-dock@ubuntu.com']

[org/gnome/shell/extensions/dash-to-panel]
# The app grid button at the far left of the bar carries our emblem instead of
# GNOME's dot grid. It is an SVG, so it scales to the button without stretching.
show-apps-icon-file='/usr/share/pixmaps/moalgebry-emblem.svg'

[org/gnome/desktop/background]
picture-uri='file://${MOALGEBRY_WALLPAPER:-/usr/share/backgrounds/moalgebry/moalgebry-wallpaper-dark.png}'
picture-uri-dark='file://${MOALGEBRY_WALLPAPER:-/usr/share/backgrounds/moalgebry/moalgebry-wallpaper-dark.png}'
picture-options='zoom'
EOF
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
echo "=== dash-to-panel settings ==="
# The values the session actually has, not the defaults we wrote: if the panel is
# laid out wrong at some screen size, the first question is which numbers it used.
for key in panel-position panel-size panel-sizes panel-lengths taskbar-position appicon-margin; do
    printf '%s: %s\n' "$key" \
        "$(sudo -u live env DISPLAY=:0 XAUTHORITY="${XAUTHORITY:-}" \
            DBUS_SESSION_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS" \
            gsettings get org.gnome.shell.extensions.dash-to-panel "$key" 2>/dev/null)"
done
printf 'favorite-apps: %s\n' \
    "$(sudo -u live env DISPLAY=:0 XAUTHORITY="${XAUTHORITY:-}" \
        DBUS_SESSION_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS" \
        gsettings get org.gnome.shell favorite-apps 2>/dev/null)"
echo "=== panel probe ==="
# What the panel contains, and where. Zero children and children pushed off the
# left edge are different bugs and a screenshot cannot tell them apart.
sudo -u live env DISPLAY=:0 XAUTHORITY="${XAUTHORITY:-}" \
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
    # Each step below has the same shape: start the program, wait until its
    # window is really on the screen, announce it, then hold it there. The
    # picture is taken after the announcement, so a window killed the moment it
    # is announced is photographed as an empty desktop, which is what the last
    # run's frames were: the window tree at the end shows Settings mapped at
    # 1030x690 while settings.png shows no window at all.
    as_live() {
        sudo -u live env DISPLAY=:0 XAUTHORITY="${XAUTHORITY:-}" \
            DBUS_SESSION_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS" "$@"
    }
    window_tree() {
        as_live xwininfo -root -tree 2>/dev/null
    }
    wait_window() {
        pattern="$1"; limit="${2:-120}"; waited=0
        while [ "$waited" -lt "$limit" ]; do
            hit=$(window_tree | grep -iE "$pattern" | head -2)
            if [ -n "$hit" ]; then
                echo "window up after ${waited}s: $(echo "$hit" | head -1)"
                return 0
            fi
            sleep 5; waited=$((waited + 5))
        done
        echo "no window matched /$pattern/ within ${limit}s"
        return 1
    }
    hold_window() { sleep 25; }

    # The screen blanks after a few idle minutes, and a blanked screen is a black
    # picture: settings.png came back as a single colour while the window tree
    # taken at the same moment listed Settings mapped at 1030x690. Keeping the
    # display awake is done here, before the first picture, not at the end.
    as_live gsettings set org.gnome.desktop.session idle-delay 0 >/dev/null 2>&1 || true
    as_live gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-ac-type nothing >/dev/null 2>&1 || true
    as_live xset s off -dpms >/dev/null 2>&1 || true

    # Our own welcome window: the second milestone has to open from a real
    # session and look like ours, not like a terminal.
    echo "--- welcome before launch ---"
    ps -u live -o pid,etime,cmd --no-headers | grep -i 'moalgebry-welcome' | grep -v grep || echo "(none running)"
    pkill -u live -f moalgebry-welcome || true
    sleep 2
    # A window that never appears has to say where it stopped. The watchdog dumps
    # every thread's stack after 45s and exits, so the console shows whether the
    # app reached its main loop without a window or is stuck inside a call.
    as_live env PYTHONUNBUFFERED=1 timeout 120 python3 -c '
import faulthandler, sys
faulthandler.dump_traceback_later(45, repeat=False)
sys.argv = ["moalgebry-welcome"]
path = "/usr/local/bin/moalgebry-welcome"
exec(compile(open(path).read(), path, "exec"))
' 2>&1 | tail -60 &
    welcome_pid=$!
    wait_window 'moalgebry|welcome' 120 \
        || ps -u live -o pid,stat,etime,cmd --no-headers | grep -i welcome | grep -v grep
    echo "=== welcome shown ==="
    hold_window
    kill "$welcome_pid" 2>/dev/null || true
    pkill -u live -f moalgebry-welcome || true
    sleep 3
    # Settings, which is where he asked for the dark switch, the icon set and the
    # wallpaper to be reachable without us. GNOME 50 does not keep the old
    # "appearance" panel id, so the list it accepts is printed rather than
    # guessed at again.
    # Which program owns the first-run window, so it is named rather than guessed
    # from its picture, and whether the suppression actually held.
    echo "--- first-run processes ---"
    ps -u live -o pid,cmd --no-headers | grep -iE 'initial-setup|tour|welcome' | grep -v grep || echo "(none)"
    ls /etc/xdg/autostart/*.desktop 2>/dev/null | tr '\n' ' '; echo
    ls /etc/systemd/user/ 2>/dev/null | tr '\n' ' '; echo
    echo "--- control center panels ---"
    as_live gnome-control-center --list 2>&1 | head -40 || true
    as_live gnome-control-center background &
    sleep 20
    if ! window_tree | grep -qi control; then
        as_live gnome-control-center appearance &
    fi
    wait_window 'control' 120
    echo "=== settings shown ==="
    hold_window
    pkill -u live -f gnome-control-center || true
    sleep 3
    # The software store, to see which sources it actually shows in this image.
    as_live gnome-software &
    wait_window 'software' 300 \
        || { echo "--- gnome-software process ---"; \
             ps -u live -o pid,etime,cmd --no-headers | grep -i software | grep -v grep; \
             journalctl -b -o cat --no-pager | grep -i 'gnome-software' | tail -20; }
    echo "=== software shown ==="
    hold_window
    pkill -u live -f gnome-software || true
    sleep 3
    # About lives in the System panel on GNOME 50.
    as_live gnome-control-center system &
    wait_window 'control' 120
    echo "=== about shown ==="
    hold_window
    pkill -u live -f gnome-control-center || true
    sleep 5
    # A blanked display is a black frame. Keep the screen awake so the lock
    # screen can actually be photographed.
    as_live gsettings set org.gnome.desktop.session idle-delay 0 >/dev/null 2>&1 || true
    as_live gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-ac-type nothing >/dev/null 2>&1 || true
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
if [ -e /etc/moalgebry-ci-install ]; then
    /usr/local/bin/moalgebry-ci-install
fi
EOF
chmod 0755 /usr/local/bin/moalgebry-ci-report
cat > /etc/xdg/autostart/moalgebry-ci-report.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=Moalgebry CI report
Exec=sudo -n /usr/local/bin/moalgebry-ci-report
X-GNOME-Autostart-enabled=true
NoDisplay=true
EOF
if grep -qs '^MOALGEBRY_CI_SHOWCASE=1$' /root/moalgebry-ci.env; then
    install -m 0644 /dev/null /etc/moalgebry-showcase
fi
judge "Add the session report"
