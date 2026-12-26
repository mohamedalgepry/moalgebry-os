#!/bin/sh
# The dates follow the session's language, and the account keeps its language.
#
# A script rather than inline command text: Calamares substitutes variables in a
# shellprocess command and refuses to run one that names a variable it does not know.
# The first attempt at this was written inline, used $lang and $user_name, and the
# install of 26 December died at job 29 of 37 with "The commands use variables that are
# not defined: lang,lang,...,user_name,accounts,...".
#
# A shellprocess command runs in the live system, not inside the target root: the
# target is the /tmp/calamares-root-* directory, which is how bootcheck.sh and
# efifallback.sh find it. The first version of this script used bare /etc paths and
# changed the live system instead - the installed machine came out with the English
# dates and no account record, while the log said it had written both, for the account
# named "live".
set -u

target=""
for candidate in /tmp/calamares-root-*; do
    if [ -d "$candidate" ]; then
        target="$candidate"
        break
    fi
done
if [ -z "$target" ]; then
    # This job runs inside the target root: shellprocess_finalise.conf has
    # dontChroot: false, because its other two commands need the target's own dpkg and
    # systemctl. Inside it the mount point Calamares uses in the live system does not
    # exist, so the glob above finds nothing and the whole install of 26 December
    # printed "no target root" while the next job, which is dontChroot: true, found
    # /tmp/calamares-root-ued79621 a second later. The target is / here.
    #
    # The live system is told apart by its own markers: a glob that finds nothing there
    # still writes nothing, which is the bug that changed the live session and left the
    # installed machine alone.
    # The live system's own root is the squashfs overlay - its boot report says
    # "root: LiveOS_rootfs overlay" - and the target's root is a real filesystem on the
    # disk, so the type of / says which one this shell is in. /run/live and /rofs are
    # the other live markers, kept in case the image ever changes its boot path.
    root_fs="$(stat -f -c %T / 2>/dev/null || echo unknown)"
    if [ "$root_fs" = "overlay" ] || [ -d /run/live ] || [ -d /rofs ]; then
        echo "no target root under /tmp/calamares-root-* and / is ${root_fs}; nothing written"
        exit 0
    fi
    echo "running inside the target root, whose / is ${root_fs}; writing to /"
else
    echo "target root: $target"
fi

# The locale is written in two places by Calamares' localecfg - /etc/default/locale
# and /etc/locale.conf, its own log says both "done" - and a change made to only one
# of them is a change the other can undo. The run of 26 December patched
# /etc/default/locale, printed LC_TIME=ar_EG.UTF-8, and the installed machine still
# came out with LC_TIME=en_US.UTF-8, which is what /etc/locale.conf holds.
locale_file="$target/etc/default/locale"
lang="$(sed -n 's/^LANG=//p' "$locale_file" 2>/dev/null | head -1)"
if [ -z "$lang" ]; then
    lang="$(sed -n 's/^LANG=//p' "$target/etc/locale.conf" 2>/dev/null | head -1)"
fi

if [ -z "$lang" ]; then
    echo "no LANG in $target/etc/default/locale or /etc/locale.conf; the dates keep the installer's choice"
    exit 0
fi

# The installer leaves LC_TIME in English for an Arabic session - /etc/default/locale
# comes out as LANG=ar_EG.UTF-8 beside LC_TIME=en_US.UTF-8 - and the panel clock then
# reads "Sat Dec 26" on an Arabic desktop while every window is Arabic. Only LC_TIME is
# changed: the number, money and address formats stay as the installer set them, so an
# amount is never shown in digits a person does not read.
for locale_file in "$target/etc/default/locale" "$target/etc/locale.conf"; do
    [ -f "$locale_file" ] || continue
    if grep -q '^LC_TIME=' "$locale_file"; then
        sed -i "s|^LC_TIME=.*|LC_TIME=${lang}|" "$locale_file"
    else
        printf 'LC_TIME=%s\n' "$lang" >> "$locale_file"
    fi
    echo "dates follow the session language: LC_TIME=${lang} in ${locale_file}"
done

# The account's own language, which the greeter asks for first. Without this file every
# language change made from Settings is lost at the next login, because AccountsService
# has nowhere to keep it: the installed system of 26 December had no
# /var/lib/AccountsService/users/moalgebry at all.
# The live session's account is still in the target here - it is deleted later, at
# the targetclean job - so the first uid above 1000 is "live", not the account the
# person will use. The record was written for live and removed along with it, which is
# why the installed machine of 26 December had no AccountsService record at all while
# this script printed that it had written one.
user_names="$(awk -F: '$3 >= 1000 && $3 < 60000 && $7 !~ /(nologin|false)$/ && $1 != "live" {print $1}' "$target/etc/passwd")"
if [ -z "$user_names" ]; then
    echo "no account found; the AccountsService record is left alone"
    exit 0
fi

install -d -m 0700 "$target/var/lib/AccountsService/users" || exit 1
for user_name in $user_names; do
    accounts="$target/var/lib/AccountsService/users/${user_name}"
    if [ ! -f "$accounts" ]; then
        printf '[User]\nLanguage=%s\nXSession=ubuntu\nSystemAccount=false\n' "$lang" > "$accounts"
    else
        # Anything the file already holds is kept: a language is set here, nothing else
        # is removed.
        grep -q '^\[User\]' "$accounts" || sed -i '1i [User]' "$accounts"
        if grep -q '^Language=' "$accounts"; then
            sed -i "s|^Language=.*|Language=${lang}|" "$accounts"
        else
            sed -i "/^\[User\]/a Language=${lang}" "$accounts"
        fi
    fi
    chmod 0600 "$accounts"
    echo "account language recorded for ${user_name}: ${lang}"
done
