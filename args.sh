#!/bin/bash

#=================================================
#           PLEASE READ THIS BEFORE EDITING
#=================================================
# This file is used to set the environment variables for the build process.
# Before building Moalgebry, you should edit this file to customize the build process.
# It is sourced by the build script and should not be executed directly.
# You can edit this file to customize the build process.
# However, you should not change the variable names or the structure of the file.
# After editing this file, you can run the build script `make` to start the build process.

#==========================
# Builder Environment Variables
#==========================
export DEBIAN_FRONTEND=noninteractive
SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
export SCRIPT_DIR

#==========================
# Language Information
#==========================

# Build environment locale — strictly enforced to English.
# LC_ALL explicitly overrides all individual LC_* variables.
export LC_ALL=en_US.UTF-8
export LANG=en_US.UTF-8
export LANGUAGE=en_US:en

# ── Language pack codes ────────────────────────────────────────────────────
#
# 29 Live languages map to 26 language-pack codes.
# (e.g., en-US/en-GB share 'en', pt-PT/pt-BR share 'pt', zh-TW/zh-HK share 'zh-hant')
#
#   en-US English (US)    zh-CN 中文 (CN)       de-DE Deutsch
#   en-GB English (UK)    zh-TW 中文 (TW)       fr-FR Français
#                         zh-HK 中文 (HK)       es-ES Español
#   ja-JP 日本語           ko-KR 한국어          it-IT Italiano
#   vi-VN Tiếng Việt      th-TH ภาษาไทย        pt-PT Português
#   ar-SA العربية          nl-NL Nederlands      pt-BR Português (Brasil)
#   sv-SE Svenska          pl-PL Polski          ru-RU Русский
#   tr-TR Türkçe           ro-RO Română          da-DK Dansk
#   uk-UA Українська       id-ID Bahasa Indonesia
#   fi-FI Suomi            hi-IN हिन्दी          el-GR Ελληνικά
#   hr-HR Hrvatski
#
# All verified present in Ubuntu apt repos.
export LANG_PACK_CODES="en de es fr it pt ru zh-hans ja zh-hant ko vi th ar nl sv pl tr ro da uk id fi hi el hr"
_LP=""
for _c in $LANG_PACK_CODES; do
    _LP="$_LP language-pack-$_c language-pack-$_c-base language-pack-gnome-$_c language-pack-gnome-$_c-base"
done
export LANGUAGE_PACKS="${_LP# }"
unset _LP _c

# ── GRUB / Live regional policy ────────────────────────────────────────────
#
# This policy configures the temporary Live environment only. The native
# installer's data/languages.json is an independent policy for the system that
# will be installed, so users may boot one region and install another.
#
# 30 entries — one per Live boot language.
# Format: locale_code|GRUB label|timezone|XKB layout
export SUPPORTED_LIVE_REGIONS="
en_US|English (United States)|America/New_York|us
en_GB|English (United Kingdom)|Europe/London|gb
zh_CN|Simplified Chinese (China Mainland)|Asia/Shanghai|us
zh_TW|Traditional Chinese (Taiwan)|Asia/Taipei|us
zh_HK|Traditional Chinese (Hong Kong)|Asia/Hong_Kong|us
ja_JP|Japanese|Asia/Tokyo|jp
ko_KR|Korean|Asia/Seoul|kr
vi_VN|Vietnamese|Asia/Ho_Chi_Minh|us
th_TH|Thai|Asia/Bangkok|th
de_DE|German|Europe/Berlin|de
fr_FR|French|Europe/Paris|fr
es_ES|Spanish|Europe/Madrid|es
ru_RU|Russian|Europe/Moscow|ru
it_IT|Italian|Europe/Rome|it
pt_PT|Portuguese|Europe/Lisbon|pt
pt_BR|Portuguese (Brazil)|America/Sao_Paulo|br
ar_EG|Arabic (Egypt)|Africa/Cairo|us
ar_SA|Arabic|Asia/Riyadh|ara
nl_NL|Dutch|Europe/Amsterdam|nl
sv_SE|Swedish|Europe/Stockholm|se
pl_PL|Polish|Europe/Warsaw|pl
tr_TR|Turkish|Europe/Istanbul|tr
ro_RO|Romanian|Europe/Bucharest|ro
da_DK|Danish|Europe/Copenhagen|dk
uk_UA|Ukrainian|Europe/Kiev|ua
id_ID|Indonesian|Asia/Jakarta|id
fi_FI|Finnish|Europe/Helsinki|fi
hi_IN|Hindi|Asia/Kolkata|us
el_GR|Greek|Europe/Athens|gr
hr_HR|Hrvatski|Europe/Zagreb|hr
"

#==========================
# OS system information
#==========================

# This is the target Ubuntu version code name for the build.
# It should match the Ubuntu version you are building against.
# For example, if you are building against Ubuntu 22.04 LTS, this should be "jammy".
# If you are building against Ubuntu 24.04 LTS, this should be "noble".
# If you are building against Ubuntu 24.10, this should be "oracular".
# If you are building against Ubuntu 25.04, this should be "plucky".
# If you are building against Ubuntu 25.10, this should be "questing".
# If you are building against Ubuntu 26.04, this should be "resolute".
# Can be: jammy noble oracular plucky questing resolute
export TARGET_UBUNTU_VERSION="resolute"

# This is the apt source for both the build process and the live system.
# It can be any Ubuntu mirror that you prefer.
# The default is the official Ubuntu archive; you can choose another mirror.
# The Ubuntu archive is used for both the build and the live system.
export APT_SOURCE="http://archive.ubuntu.com/ubuntu/"

# This is the name of the target OS.
# Must be lowercase without special characters and spaces
export TARGET_NAME="moalgebry"

# This is the full display name of the target OS.
# Business name. No special characters or spaces
export TARGET_BUSINESS_NAME="Moalgebry"

# Version number. Must be in the format of x.y.z
export TARGET_BUILD_VERSION="0.15.1"

# Target CPU architecture.
#   amd64 — Intel / AMD 64-bit. The only one this project supports today: an
#   arm64 ISO, archive and install have not been built or tested, so arm64 is not
#   offered anywhere a person can choose it. The code paths for it are still in
#   build.sh and the makefile, waiting for that work; build.sh refuses the value
#   until then rather than producing an image nobody has proven.
export TARGET_ARCH="${TARGET_ARCH:-$(dpkg --print-architecture)}"

# Our own package repository. Empty means the image is built with the Ubuntu
# archive only, which is the state until the repository exists. Ubuntu keeps
# the base and security updates; our repository only ever carries our packages.
# A value already in the environment wins: this file supplies the default, and a
# plain assignment here silently threw away every setting the workflow passed in.
# The repository that carries our own packages. It has a default so that `make`
# on any machine produces an image wired to our archive, without anyone having to
# know a variable exists. The CI, or a builder pointing at a staging archive, can
# still override it from the environment.
export MOALGEBRY_REPO_URL="${MOALGEBRY_REPO_URL:-https://raw.githubusercontent.com/mohamedalgepry/moalgebry-os/repo}"
export MOALGEBRY_REPO_SUITE="stable"
export MOALGEBRY_REPO_KEY_URL="${MOALGEBRY_REPO_KEY_URL:-}"

# The visual identity, as packages. Empty means the interim identity is used.
# The theme deliverable fills these in: a package from our repository plus the
# names of the GTK theme, icon theme, cursor, colour scheme and wallpaper it
# installs, so nothing about the identity is hard-coded in the builder.
export MOALGEBRY_THEME_PACKAGE="${MOALGEBRY_THEME_PACKAGE:-}"
export MOALGEBRY_GTK_THEME="Moalgebry"
export MOALGEBRY_ICON_THEME="${MOALGEBRY_ICON_THEME:-Moalgebry-Fluent}"
export MOALGEBRY_CURSOR_THEME="Adwaita"
# Same rule as the archive above: a plain assignment silently threw away the value
# a caller set, so a light build asked for from the environment was dark. The
# default is what ships; anything else has to be asked for.
export MOALGEBRY_COLOR_SCHEME="${MOALGEBRY_COLOR_SCHEME:-prefer-dark}"
export MOALGEBRY_WALLPAPER="/usr/share/backgrounds/moalgebry/moalgebry-wallpaper-dark.png"

# Which desktop the image starts on. The Mac-shaped look is GNOME's own: its top
# bar, its application grid and the dock at the bottom, which means the two
# extensions that draw our Windows-shaped desktop are off and the dock is on. The
# welcome window switches this per user; this only decides what the image ships.
export MOALGEBRY_LOOK="${MOALGEBRY_LOOK:-}"
# Which palette the Start menu is drawn in: our own, or the look's theme. The Mac
# shapes and the two theme shapes bring a theme, so the menu follows it; our own
# shapes keep our palette.
case "${MOALGEBRY_LOOK}" in
    mac|mac-simple|win11-theme|fluent) export MOALGEBRY_MENU_STYLE="${MOALGEBRY_MENU_STYLE:-theme}" ;;
    *) export MOALGEBRY_MENU_STYLE="${MOALGEBRY_MENU_STYLE:-moalgebry}" ;;
esac

if [ "${MOALGEBRY_LOOK}" = "mac" ] || [ "${MOALGEBRY_LOOK}" = "mac-simple" ]; then
    export MOALGEBRY_SHELL_DISABLED="${MOALGEBRY_SHELL_DISABLED:-'dash-to-panel@jderose9.github.com', 'arcmenu@arcmenu.com'}"
    if [ "${MOALGEBRY_LOOK}" = "mac" ]; then
        # The full Mac-shaped desktop: WhiteSur shapes the windows and the shell,
        # and our own rounded icons go with it.
        export MOALGEBRY_ICON_THEME="Moalgebry-Mac"
        export MOALGEBRY_GTK_THEME="WhiteSur-Dark"
        export MOALGEBRY_SHELL_THEME="WhiteSur-Dark"
    else
        # GNOME as it comes, with a dock: the desktop's shape changes, its theme
        # does not.
        export MOALGEBRY_ICON_THEME="Adwaita"
        export MOALGEBRY_GTK_THEME="Adwaita"
        export MOALGEBRY_SHELL_THEME=""
    fi
    # An empty array has to say what type it is: dconf cannot infer one from [].
export MOALGEBRY_FAVOURITES="@as []"
    # Both docks are named: the image's own dock is off because it cannot hide, and
    # the one that can is on.
    export MOALGEBRY_SHELL_DISABLED="${MOALGEBRY_SHELL_DISABLED:-'ubuntu-dock@ubuntu.com', 'dash-to-panel@jderose9.github.com', 'arcmenu@arcmenu.com'}"
    export MOALGEBRY_SHELL_ENABLED="${MOALGEBRY_SHELL_ENABLED:-'dash-to-dock@micxgx.gmail.com'}"
    export MOALGEBRY_SHELL_ENABLED_LINE="enabled-extensions=[${MOALGEBRY_SHELL_ENABLED}]"
    export MOALGEBRY_DOCK_AUTOHIDE="${MOALGEBRY_DOCK_AUTOHIDE:-true}"
    # Hiding behind windows is not hiding: on an empty desktop there is nothing to
    # hide behind, so the dock stayed on screen until the pointer left it. Off means
    # off - the dock shows when the pointer comes near and at no other time.
    export MOALGEBRY_DOCK_INTELLIHIDE="${MOALGEBRY_DOCK_INTELLIHIDE:-false}"
else
    export MOALGEBRY_DOCK_INTELLIHIDE="${MOALGEBRY_DOCK_INTELLIHIDE:-true}"
    # The icon set each Windows-shaped look draws with. Without this the image
    # shipped every look with the same icons, which is not a look.
    case "${MOALGEBRY_LOOK}" in
        win11) export MOALGEBRY_ICON_THEME="Moalgebry-Win11" ;;
        win10) export MOALGEBRY_ICON_THEME="Moalgebry-Win10" ;;
        # The two shapes that bring a theme of their own. Without these the image
        # started on our own windows with Windows-shaped icons and no shell theme,
        # which is neither look: the theme packages were installed and never named.
        win11-theme)
            export MOALGEBRY_ICON_THEME="Moalgebry-Win11"
            export MOALGEBRY_GTK_THEME="Win11-Dark"
            export MOALGEBRY_SHELL_THEME="Win11-Dark"
            ;;
        fluent)
            export MOALGEBRY_ICON_THEME="Moalgebry-Win11"
            export MOALGEBRY_GTK_THEME="Fluent-Dark"
            export MOALGEBRY_SHELL_THEME="Fluent-Dark"
            ;;
    esac
    export MOALGEBRY_SHELL_DISABLED="${MOALGEBRY_SHELL_DISABLED:-'ubuntu-dock@ubuntu.com'}"
    # The Windows-shaped desktop needs all three: the panel, its menu and our own
    # panel extension. This is the only place the list is decided, so a look cannot
    # leave another look's extensions running.
    export MOALGEBRY_SHELL_ENABLED_LINE="${MOALGEBRY_SHELL_ENABLED_LINE:-enabled-extensions=['dash-to-panel@jderose9.github.com', 'user-theme@gnome-shell-extensions.gcampax.github.com', 'arcmenu@arcmenu.com', 'moalgebry-panel@moalgebry']}"
    export MOALGEBRY_DOCK_AUTOHIDE="${MOALGEBRY_DOCK_AUTOHIDE:-false}"
fi

# The build switches the workflows set. Same rule: an environment value wins.
export MOALGEBRY_CI_INSTALL="${MOALGEBRY_CI_INSTALL:-0}"
export MOALGEBRY_CI_SHOWCASE="${MOALGEBRY_CI_SHOWCASE:-0}"
# The desktop layout the image ships: bottom panel, Start with our emblem in the
# centred group, the Start menu with the power entries inside it, clock and
# status at the right. This is the default for every build. Setting it to 0 puts
# the previous layout back (panel on top, app-grid button at the left, no Start
# menu); nothing else changes.
export MOALGEBRY_STARTMENU="${MOALGEBRY_STARTMENU:-1}"
export MOALGEBRY_CI_GREETER="${MOALGEBRY_CI_GREETER:-0}"
# The theme run: the live session applies each look itself and announces every frame
# on the CI report channel, because no keystroke reaches this session. CI builds only.
export MOALGEBRY_CI_THEME_LIVE="${MOALGEBRY_CI_THEME_LIVE:-0}"
