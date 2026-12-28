#!/bin/bash

set -e
set -o pipefail
set -u

print_ok "Generating locales from SUPPORTED_LIVE_REGIONS..."

if [ -z "${SUPPORTED_LIVE_REGIONS:-}" ]; then
    print_error "SUPPORTED_LIVE_REGIONS is empty or not set — cannot generate locales"
    exit 1
fi

: > /etc/locale.gen
while IFS="|" read -r code _; do
    # trim whitespace that may trail the locale code
    code=$(printf '%s' "$code" | xargs)
    [ -z "$code" ] && continue
    if [[ "$code" =~ ^[a-z]{2}_[A-Z]{2}$ ]]; then
        echo "${code}.UTF-8 UTF-8" >> /etc/locale.gen
    else
        print_warn "Skipping malformed locale code from SUPPORTED_LIVE_REGIONS: '$code'"
    fi
done <<< "$SUPPORTED_LIVE_REGIONS"

if [ ! -s /etc/locale.gen ]; then
    print_error "No valid locales extracted from SUPPORTED_LIVE_REGIONS"
    exit 1
fi

locale-gen
judge "Generate locales from SUPPORTED_LIVE_REGIONS"

# The language the session starts in, written only when a build asks for one: English
# is the default, Arabic is carried in full and chosen. /etc/default/locale is what
# pam_env hands to every session, the greeter's included, and what the installer
# passes on to the system it installs. Until now the flag never reached the chroot, so
# a build asked for in Arabic still shipped an English desktop while its own program
# was in Arabic.
# The chroot does not inherit the builder's environment, so the build flag arrives
# in the file the other build settings use; the variable itself is read first, which
# is how the same script is used outside a build.
session_language="${MOALGEBRY_CI_LANGUAGE:-}"
if [ -z "$session_language" ] && [ -r /root/moalgebry-ci.env ]; then
    session_language="$(sed -n 's/^MOALGEBRY_CI_LANGUAGE=//p' /root/moalgebry-ci.env | head -1)"
fi
if [ -n "$session_language" ]; then
    if ! grep -qxF "${session_language} UTF-8" /etc/locale.gen; then
        echo "${session_language} UTF-8 UTF-8" >> /etc/locale.gen
        locale-gen
    fi
    printf 'LANG=%s\nLANGUAGE=%s\n' "$session_language" "$session_language" > /etc/default/locale
    print_ok "The session starts in ${session_language}"
else
    # English stays the default. Arabic is a language the image carries in full and
    # a build or an installer can choose; it is not what everyone is given.
    print_ok "The session keeps the image's own language; none was asked for"
fi

# The Arabic strings GNOME Software's own catalogue is missing. Its update reminder
# is untranslated in the catalogue gnome-software-common ships, so an Arabic desktop
# shows it in English; the package installs that same catalogue with the two strings
# translated and everything else untouched. It is installed here, with the language,
# rather than with the desktop's look: what it changes is what the desktop says, not
# how it looks.
translations=(/root/packages/moalgebry-translations-ar_*_all.deb)
shopt -s nullglob
found=()
for candidate in "${translations[@]}"; do
    [ -e "$candidate" ] && found+=("$candidate")
done
shopt -u nullglob
if [ ${#found[@]} -eq 0 ]; then
    print_warn "No moalgebry-translations-ar package in packages/: the update reminder stays English"
else
    newest=$(printf '%s\n' "${found[@]}" | sort -V | tail -1)
    apt install -y --no-install-recommends "$newest"
    print_ok "Arabic translations installed from $(basename "$newest")"
fi
if [ -f /usr/share/locale/ar/LC_MESSAGES/gnome-software.mo ]; then
    print_ok "Arabic catalogue: $(stat -c%s /usr/share/locale/ar/LC_MESSAGES/gnome-software.mo) bytes, diverted copy $([ -f /usr/share/locale/ar/LC_MESSAGES/gnome-software.mo.moalgebry ] && echo present || echo missing)"
fi
