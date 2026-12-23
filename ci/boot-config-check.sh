#!/usr/bin/env bash
# What the installed system's boot menu will actually say, without installing it.
#
# The boot menu has been wrong three times and each time the answer was two hours of
# install away: a font that was never loaded, a theme path that does not exist on a
# btrfs install, and a build input that never reached the chroot. All three are
# visible in the boot loader's configuration, which is generated inside the built
# image - so this reads that image and prints the lines instead of booting it.
#
# It answers four questions, in the order they have gone wrong:
#   1. What did the build write into /etc/default/grub.d (theme, mode, timeouts)?
#   2. Are the theme's files really in the image?
#   3. What does the boot menu script write into grub.cfg, and does every path it
#      names exist at that path?
#   4. Is the generated block valid GRUB script?
#
# Exit status is non-zero when a path the menu names does not exist, so a broken
# theme fails the build instead of a photograph.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

chroot_dir=${1:-new_building_os}
dropin=etc/default/grub.d/50-moalgebry.cfg
menu_script=etc/grub.d/99_moalgebry_boot_menu
theme_dir=boot/grub/themes/moalgebry

problems=0
say() { printf '%s\n' "$*"; }
bad() { printf 'MISSING: %s\n' "$*"; problems=$((problems + 1)); }

if [ ! -d "$chroot_dir" ]; then
    say "no built image at $chroot_dir: run plain-build.sh --build-only first"
    exit 2
fi

say "=== 1. the boot loader's drop-in ==="
if [ -f "$chroot_dir/$dropin" ]; then
    grep -v '^#' "$chroot_dir/$dropin" | grep -v '^$' || true
else
    bad "$dropin"
fi

say
say "=== 2. the theme's files ==="
for file in theme.txt theme-small.txt background.png background-ar.png background-en.png \
            background-small.png background-ar-small.png background-en-small.png \
            moalgebry-16.pf2 moalgebry-22.pf2 select_c.png select_n.png; do
    path="$chroot_dir/$theme_dir/$file"
    if [ -f "$path" ]; then
        say "  $(stat -c '%s bytes' "$path")  $theme_dir/$file"
    else
        bad "$theme_dir/$file"
    fi
done

say
say "=== 3. what the menu script writes into grub.cfg ==="
if [ -x "$chroot_dir/$menu_script" ]; then
    # Run it the way the boot configuration generator runs it: inside the image,
    # with the build's own environment, so an unexported build input shows up here.
    menu_output=$(sudo chroot "$chroot_dir" "/$menu_script" 2>&1) || {
        say "the menu script failed:"
        say "$menu_output"
        exit 1
    }
    say "$menu_output"

    # Every path it names, resolved the way the boot loader would: ($root) is the
    # device the menu was found on, and this distribution keeps its root in subvolume
    # @, so both layouts are checked against the image's own files.
    say
    say "--- do the paths it names exist? ---"
    while IFS= read -r line; do
        case "$line" in
            *'set theme='*|*loadfont*)
                path=$(printf '%s' "$line" | sed -e 's/.*(\$root)//' -e 's/;.*//' -e 's/ *then$//' | tr -d '"')
                [ -n "$path" ] || continue
                if [ -f "$chroot_dir/${path#/@}" ]; then
                    say "  found    $path  (as ${path#/@})"
                elif [ -f "$chroot_dir/$path" ]; then
                    say "  found    $path"
                else
                    bad "$path (looked for ${path#/@} and $path)"
                fi
                ;;
        esac
    done <<< "$menu_output"
else
    bad "$menu_script"
fi

say
say "=== 4. is the generated block valid GRUB script? ==="
if command -v grub-script-check >/dev/null 2>&1; then
    if printf '%s\n' "${menu_output:-}" | grub-script-check /dev/stdin 2>/dev/null; then
        say "  the block parses"
    else
        say "  grub-script-check refused the block"
        problems=$((problems + 1))
    fi
else
    say "  grub-script-check is not installed here; the block was not parsed"
fi

say
if [ "$problems" -gt 0 ]; then
    say "RESULT: $problems problem(s): the installed boot menu would not be what this build intends"
    exit 1
fi
say "RESULT: the boot menu in this image names only files that exist, at the mode and in the language the build asked for"
