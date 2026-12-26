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
: "${MOALGEBRY_SHELL_ENABLED_LINE:=}"
# A control run builds the image without the extensions this project adds: the shell
# then starts as Ubuntu's own, which is how a portal or shell defect is told apart
# from the base it sits on.
if [ "${MOALGEBRY_CI_SKIP_EXTENSIONS:-0}" = "1" ]; then
    MOALGEBRY_SHELL_ENABLED_LINE=""
    MOALGEBRY_SHELL_DISABLED="'arcmenu@arcmenu.com', 'dash-to-panel@jderose9.github.com', 'moalgebry-panel@moalgebry'"
fi
: "${MOALGEBRY_FAVOURITES:=['firefox_firefox.desktop']}"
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
