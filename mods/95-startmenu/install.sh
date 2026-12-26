#!/bin/bash
set -e
set -o pipefail
set -u

# The desktop this image ships: the panel along the bottom, Start carrying our
# emblem in the centred group with the running apps beside it, the Start menu
# with the power entries inside it, and the clock and status at the right.
#
# This is the default for every build, so an image a person installs looks like
# the one that was approved. The previous layout (panel on top, app-grid button
# at the far left, no Start menu) is one setting away: build with
# MOALGEBRY_STARTMENU=0 and this mod stands down, leaving the defaults package's
# layout in place untouched. Nothing else changes either way.
# The chroot does not inherit the builder's environment, so the flag arrives in
# the same file the other build settings use.
startmenu_flag="${MOALGEBRY_STARTMENU:-1}"
if [[ -f /root/moalgebry-ci.env ]]; then
    from_file="$(sed -n 's/^MOALGEBRY_STARTMENU=//p' /root/moalgebry-ci.env)"
    if [[ -n "${from_file:-}" ]]; then
        startmenu_flag="$from_file"
    fi
fi
if [[ "${startmenu_flag:-1}" == "0" ]]; then
    print_info "Start menu layout switched off (MOALGEBRY_STARTMENU=0); keeping the previous layout."
    exit 0
fi

if [[ -f /root/moalgebry-repo.env ]]; then
    # shellcheck disable=SC1091
    . /root/moalgebry-repo.env
fi

arcmenu_package=gnome-shell-extension-arcmenu
# The package in the tree is the one this build was made from, so it is the one that
# goes in. The archive is a copy of it for people who install the image and then
# update; asking apt for the package instead installed whatever the archive last
# held, which is not the same file, and the archive has not published since 22
# December because the signing key is not available to that workflow. Falling back to
# apt keeps a tree without the package buildable.
install_our_package "$arcmenu_package"
judge "Install ArcMenu"

# A control run for the portal: ArcMenu as upstream ships it, without the Arabic
# catalogue this project adds, and without any of the settings below. It answers one
# question and nothing else: whether the deadlock between the shell and the desktop
# portal comes from our changes to ArcMenu or from ArcMenu itself.
if [ "${MOALGEBRY_CI_STOCK_ARCMENU:-0}" = "1" ]; then
    print_warn "CONTROL RUN: ArcMenu is being left exactly as upstream ships it"
    rm -f /usr/share/gnome-shell/extensions/arcmenu@arcmenu.com/locale/ar/LC_MESSAGES/arcmenu.mo
fi

print_ok "Installing the panel extension that keeps power out of the panel..."
here_files="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/files"
install -d -m 0755 /usr/share/gnome-shell/extensions
rm -rf /usr/share/gnome-shell/extensions/moalgebry-panel@moalgebry
cp -r "$here_files/moalgebry-panel@moalgebry" /usr/share/gnome-shell/extensions/
chmod 0755 /usr/share/gnome-shell/extensions/moalgebry-panel@moalgebry
judge "Install the Moalgebry panel extension"

print_ok "Applying the Start menu layout..."
install -d -m 0755 /etc/dconf/db/local.d
# Sorted after 90-moalgebry so the keys below win over the shipped defaults: the
# extension list has to name ArcMenu as well as the two the defaults enable.
# The extension list belongs to the look, not to this mod: it is written by the
# theme defaults from the same variable every look goes through. This file used to
# name the panel and the menu here, and because it sorts after the theme defaults it
# won - so the Mac-shaped look still booted into the Windows-shaped panel.
{
if [ -n "${MOALGEBRY_SHELL_ENABLED_LINE:-}" ]; then
    printf '[org/gnome/shell]\n%s\n\n' "$MOALGEBRY_SHELL_ENABLED_LINE"
fi
cat <<'EOF'
[org/gnome/shell/extensions/dash-to-panel]
# The Start button is ArcMenu's, not the app-grid button's: two buttons in one
# place is one too many.
show-apps-button=false
panel-position='BOTTOM'
panel-size=44
# The centre box and the taskbar are given the same position and listed next to
# each other, so Dash to Panel treats them as one group and centres the pair on the
# monitor: ArcMenu's button lives in the centre box, so Start ends up at the left
# edge of the running apps rather than alone at the far left or off to the right,
# which is where it landed when the centre box was still on the right. The clock
# and the status icons stay at the right.
panel-element-positions='{"0":[{"element":"showAppsButton","visible":false,"position":"stackedTL"},{"element":"activitiesButton","visible":false,"position":"stackedTL"},{"element":"leftBox","visible":true,"position":"stackedTL"},{"element":"centerBox","visible":true,"position":"centerMonitor"},{"element":"taskbar","visible":true,"position":"centerMonitor"},{"element":"rightBox","visible":true,"position":"stackedBR"},{"element":"dateMenu","visible":true,"position":"stackedBR"},{"element":"systemMenu","visible":true,"position":"stackedBR"},{"element":"desktopButton","visible":true,"position":"stackedBR"}]}'

[org/gnome/shell/extensions/dash-to-panel]
# The Dash to Panel version is recorded by the theme step for both layouts, from
# the installed extension itself; writing it here as well would override that with
# a number that can go stale.

[org/gnome/shell/extensions/arcmenu]
# 'redmond' is the Windows 10 shape: the app list and tiles, with the power
# control inside the menu rather than in a status menu on the far right.
menu-layout='redmond'
# The app grid's cells are 80px wide in this layout, and names like "Advanced
# Network Configuration" were cut to "Advanced Network ..." in them. A wider cell
# and a two-line label let the name be read without renaming somebody else's app.
icon-size-grid={'width': 124, 'height': 104, 'size': 40}
multi-lined-labels=true
menu-button-appearance='Icon'
# Centred with the taskbar: ArcMenu adds its button to the panel's centre box, so
# Start sits at the left edge of the centred group rather than alone at the far
# left of the screen.
position-in-panel='Center'
menu-button-position-offset=0
# Our emblem, the same artwork the app grid button carries, as a PNG: a symbolic
# SVG is recoloured by the shell to its foreground colour, which made the button
# grey instead of our cyan.
menu-button-icon='/usr/share/pixmaps/moalgebry-emblem-small-48.png'
menu-button-icon-size=22
# Super opens the menu, which is what a Windows user presses.
arcmenu-hotkey=['Super_L']
power-display-style='Icon'
# The menu's colours belong to the look, not to this file: our own looks keep our
# palette and a look that brings a theme lets that theme draw the menu. They are
# written by the theme defaults from the same variable every look goes through, so
# choosing Fluent does not leave our dark navy menu on a Fluent desktop.
EOF
} > /etc/dconf/db/local.d/95-moalgebry-startmenu

# The two control runs. The Super key is registered by the extension as a global
# shortcut, and GNOME 50's shell answers those through the desktop portal's
# GlobalShortcuts interface - the same portal whose backend asks the shell for its
# provider. That circle is the deadlock this run is chasing, so the hotkey is the
# first thing to leave out.
if [ "${MOALGEBRY_CI_NO_ARCMENU_HOTKEY:-0}" = "1" ]; then
    # Deleting our line is not enough: the key's own default in ArcMenu's schema is
    # ['Super_L'] as well, so the extension would register the same hotkey anyway. The
    # list is emptied and the overlay-key override turned off, which is the only way a
    # run can say whether the overlay-key handling is what holds the shell.
    print_warn "CONTROL RUN: ArcMenu gets no hotkey and leaves the overlay-key alone"
    sed -i "/^arcmenu-hotkey=/d" /etc/dconf/db/local.d/95-moalgebry-startmenu
    printf "arcmenu-hotkey=[]\narcmenu-hotkey-overlay-key-enabled=false\n" \
        >> /etc/dconf/db/local.d/95-moalgebry-startmenu
fi
if [ "${MOALGEBRY_CI_STOCK_ARCMENU:-0}" = "1" ]; then
    # Everything this project decides about the menu, gone: the section is removed
    # whole so the extension runs on its own defaults.
    awk '
        /^\[org\/gnome\/shell\/extensions\/arcmenu\]$/ { skip = 1; next }
        skip && /^\[/ { skip = 0 }
        !skip { print }
    ' /etc/dconf/db/local.d/95-moalgebry-startmenu > /tmp/95-stock
    mv /tmp/95-stock /etc/dconf/db/local.d/95-moalgebry-startmenu
fi
if command -v dconf >/dev/null 2>&1; then
    dconf update || true
fi
judge "Apply the Start menu layout"

print_ok "Start menu layout applied: panel at the bottom, Start with our emblem in the centred group, power inside the menu."
