#!/bin/bash
# Print the dconf key file that carries this image's theme defaults.
#
# It is a program rather than a heredoc inside the mod so that the same text can be
# compiled and checked by a test, without building an image: dconf rejects a key
# file whole for one bad line, and the session then quietly falls back to GNOME's
# own defaults. Two such lines shipped before this existed.
set -euo pipefail

: "${MOALGEBRY_GTK_THEME:=Moalgebry}"
: "${MOALGEBRY_SHELL_THEME:=}"
: "${MOALGEBRY_ICON_THEME:=Moalgebry-Clear}"
: "${MOALGEBRY_CURSOR_THEME:=Adwaita}"
: "${MOALGEBRY_COLOR_SCHEME:=prefer-dark}"
: "${MOALGEBRY_SHELL_DISABLED:='ubuntu-dock@ubuntu.com'}"
: "${MOALGEBRY_SHELL_ENABLED_LINE:=enabled-extensions=['ding@rastersoft.com', 'dash-to-panel@jderose9.github.com', 'user-theme@gnome-shell-extensions.gcampax.github.com', 'arcmenu@arcmenu.com', 'moalgebry-panel@moalgebry']}"
# ding@rastersoft.com draws the icons on the desktop, and it was installed but never
# enabled, so the image had no desktop icons at all: the installer's launcher sat in
# ~/Desktop as a file that nothing drew (run 53235080730 - the frames show wallpaper,
# dock and panel and not one icon). Ubuntu enables it by default; the list above is
# this image's own default look, which is the Windows-shaped one, plus the icons.
# A control run builds the image without one of the extensions this project adds, or
# without any of them: the shell then starts the way Ubuntu ships it, which is how a
# defect in the portal or in the shell is told apart from the base it sits on. The
# run of 26 December answered the first half of that: with none of them the portal
# reached "active", and with all of them it stayed in "activating", so the next
# question is which one.
skip_extensions() {  # $1 = uuid to take out of the enabled list
    local uuid="$1"
    MOALGEBRY_SHELL_ENABLED_LINE=$(printf '%s' "${MOALGEBRY_SHELL_ENABLED_LINE}" \
        | sed "s/'${uuid}', //; s/, '${uuid}'//; s/'${uuid}'//")
    case "${MOALGEBRY_SHELL_DISABLED}" in
        *"'${uuid}'"*) ;;
        *) MOALGEBRY_SHELL_DISABLED="${MOALGEBRY_SHELL_DISABLED}, '${uuid}'" ;;
    esac
}

case "${MOALGEBRY_CI_SKIP_EXTENSIONS:-0}" in
    ""|0) ;;
    all|1)
        MOALGEBRY_SHELL_ENABLED_LINE=""
        for uuid in arcmenu@arcmenu.com dash-to-panel@jderose9.github.com moalgebry-panel@moalgebry; do
            case "${MOALGEBRY_SHELL_DISABLED}" in
                *"'${uuid}'"*) ;;
                *) MOALGEBRY_SHELL_DISABLED="${MOALGEBRY_SHELL_DISABLED}, '${uuid}'" ;;
            esac
        done
        ;;
    arcmenu)
        skip_extensions arcmenu@arcmenu.com
        ;;
    dash-to-panel)
        skip_extensions dash-to-panel@jderose9.github.com
        skip_extensions moalgebry-panel@moalgebry
        ;;
    moalgebry-panel)
        # Our own extension, so this is the answer that matters most: if the portal
        # comes up with only this one left off, the defect is in our code and not in
        # an extension we ship from upstream.
        skip_extensions moalgebry-panel@moalgebry
        ;;
esac
# What the panel carries from the first login: our own settings window, the store,
# the browser, the terminal and the file manager. It used to be Firefox alone, and
# Firefox is not even the browser this image installs - the default browser is Brave
# (mods/90-default-browser) - so the one pinned entry on a fresh desktop opened
# nothing. The ids are checked against the image by the report's ci-apps block.
: "${MOALGEBRY_FAVOURITES:=['moalgebry-settings.desktop', 'org.gnome.Software.desktop', 'brave-browser.desktop', 'org.gnome.Ptyxis.desktop', 'org.gnome.Nautilus.desktop']}"
: "${MOALGEBRY_DOCK_AUTOHIDE:=false}"
: "${MOALGEBRY_DOCK_INTELLIHIDE:=true}"
: "${MOALGEBRY_WALLPAPER:=/usr/share/backgrounds/moalgebry/moalgebry-wallpaper-dark.png}"
: "${dtp_version:=74}"
: "${MOALGEBRY_MENU_STYLE:=moalgebry}"
# Whether the Start menu keeps our palette or the look's theme draws it.
if [ "${MOALGEBRY_MENU_STYLE}" = "moalgebry" ]; then
    menu_override=true
else
    menu_override=false
fi

cat <<EOF
[org/gnome/desktop/input-sources]
# The installer writes us,ara with grp:alt_shift_toggle into /etc/default/keyboard,
# and a GNOME session on Wayland never reads that file: it keeps its own list of
# sources, and that list was empty, so an Arabic desktop had no way to type Arabic.
# Both ways of switching are set: Super+Space is GNOME's own shortcut for the source
# list, and grp:alt_shift_toggle is the XKB option people expect.
sources=[('xkb', 'us'), ('xkb', 'ar')]
xkb-options=['grp:alt_shift_toggle']

[org/gnome/desktop/interface]
gtk-theme='${MOALGEBRY_GTK_THEME}'
# Clear is the shipped icon set. Fluent stays installed underneath as the
# fallback, so a missing icon in Clear resolves to a Fluent one rather than to a
# blank square.
icon-theme='${MOALGEBRY_ICON_THEME}'
cursor-theme='${MOALGEBRY_CURSOR_THEME}'
color-scheme='${MOALGEBRY_COLOR_SCHEME}'
# libadwaita takes switches, selections and focus rings from the desktop's accent
# setting, not from the accent colour in our stylesheet. Nobody had ever set it,
# so every switch in our own apps was Ubuntu's orange.
accent-color='teal'

[org/gnome/shell]
# Which desktop this image starts on. The Mac-shaped look is GNOME's own: its top
# bar, its application grid, and the dock at the bottom, so the two extensions that
# draw our Windows-shaped desktop are off and the dock is on. Every other look is
# the reverse. The welcome window switches between them per user; this is only the
# default the image starts with.
disabled-extensions=[${MOALGEBRY_SHELL_DISABLED}]
${MOALGEBRY_SHELL_ENABLED_LINE}
# The Mac-shaped dock holds what is running, not a row of pinned applications:
# those belong to the panel looks, which draw them in the panel. Empty here so the
# dock is dynamic from the first session; the welcome window puts a person's own
# list back when they leave the look.
favorite-apps=${MOALGEBRY_FAVOURITES}

[org/gnome/shell/extensions/dash-to-dock]
dock-position='BOTTOM'
autohide=${MOALGEBRY_DOCK_AUTOHIDE}
autohide-in-fullscreen=${MOALGEBRY_DOCK_AUTOHIDE}
intellihide=${MOALGEBRY_DOCK_INTELLIHIDE}

[org/gnome/shell/extensions/dash-to-panel]
# Dash to Panel announces itself with "Dash to Panel has been updated!" whenever
# the version it is running differs from the version recorded here, and a brand
# new install has no record at all, so it fired on the first boot of every image.
# The version is written from the installed extension itself, below, so this can
# never drift from what is actually shipped.
extension-version=${dtp_version}
# The app grid button at the far left of the bar carries our emblem instead of
# GNOME's dot grid. It points at the small-size cut of the artwork, not the
# display one: the mark is drawn as thin bands, and at 22px the thin cut reads as a
# faint wireframe. The small cut is the same shape with heavier bands.
show-apps-icon-file='/usr/share/pixmaps/moalgebry-emblem-small.svg'

EOF
# The Start menu, which is ArcMenu's, and whose colours are a decision of the look:
# our own looks use our palette, and a look that brings a theme lets that theme draw
# the menu. A Fluent desktop with our dark navy menu in the middle of it is two designs
# on one screen, and the menu is the first thing a person opens.
cat <<EOF
[org/gnome/shell/extensions/arcmenu]
override-menu-theme=${menu_override}
EOF
if [ "${MOALGEBRY_MENU_STYLE}" = "moalgebry" ]; then
cat <<EOF
# [name, menu bg, menu fg, border colour, border width, radius, font size, separator,
# hover bg, hover fg, active bg, active fg].
menu-themes=[['Moalgebry', 'rgba(14,19,23,0.97)', 'rgb(236,240,244)', 'rgba(255,255,255,0.09)', '1', '12', '10', 'rgba(255,255,255,0.09)', 'rgba(18,216,238,0.18)', 'rgb(255,255,255)', 'rgba(18,216,238,0.28)', 'rgb(255,255,255)']]
menu-button-bg-color='rgba(0,0,0,0)'
menu-button-fg-color='rgb(18,216,238)'
menu-button-hover-bg-color='rgba(18,216,238,0.16)'
menu-button-active-bg-color='rgba(18,216,238,0.26)'
menu-button-border-radius=8
EOF
fi

# The shell's own theme, when the look brings one: the extension has to be running
# for the shell to read a name at all.
if [ -n "${MOALGEBRY_SHELL_THEME}" ]; then
cat <<EOF
[org/gnome/shell/extensions/user-theme]
name='${MOALGEBRY_SHELL_THEME}'

EOF
fi
cat <<EOF
[org/gnome/desktop/background]
picture-uri='file://${MOALGEBRY_WALLPAPER}'
picture-uri-dark='file://${MOALGEBRY_WALLPAPER}'
picture-options='zoom'
EOF
