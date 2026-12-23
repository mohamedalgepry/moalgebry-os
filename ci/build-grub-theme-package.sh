#!/usr/bin/env bash
# Package the boot menu theme as moalgebry-grub-theme.
#
# The theme is a background, a selected-entry bar and a font, and the font is the
# part that has to be built: GRUB does not read TrueType, it reads its own .pf2
# bitmap format. It is built here from DejaVu Sans, which is the one font in the
# image that carries both the Latin the menu entries are written in and the Arabic
# the instruction under the mark is written in, including the joined forms GRUB
# picks from when it shapes Arabic.
#
# The family name is set to Moalgebry so that the theme can name one font and be
# right: GRUB looks a font up by "family style size", and a name it does not find
# makes it drop the whole theme and draw its own blue box.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

pkg=moalgebry-grub-theme
version=${GRUB_THEME_VERSION:-1.0.0}
out=packages/${pkg}_${version}_all.deb
source_font=${GRUB_THEME_FONT:-/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf}
theme=theme/grub

for tool in grub-mkfont dpkg-deb; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "FATAL: $tool is not installed; the theme cannot be built" >&2
        exit 1
    fi
done
if [ ! -f "$source_font" ]; then
    echo "FATAL: no font at $source_font" >&2
    exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
stage="$work/stage"
theme_dir="$stage/boot/grub/themes/moalgebry"
doc_dir="$stage/usr/share/doc/$pkg"
install -d "$theme_dir" "$doc_dir" "$stage/DEBIAN"

install -m 0644 "$theme/theme.txt" "$theme_dir/theme.txt"
# Both languages travel in the package. The one that matches the system's own
# language is copied over background.png when the boot configuration is generated,
# so the boot screen speaks the language the session speaks.
install -m 0644 "$theme/background-ar.png" "$theme_dir/background-ar.png"
install -m 0644 "$theme/background-en.png" "$theme_dir/background-en.png"
install -m 0644 "$theme/background.png" "$theme_dir/background.png"
# The small-screen set: the same theme drawn for a screen 768 pixels tall, with the
# mark smaller than proportion would make it and the menu text at 16 instead of 22.
# Which one a machine gets is decided when its boot configuration is generated.
install -m 0644 "$theme/theme-small.txt" "$theme_dir/theme-small.txt"
for variant in background background-ar background-en; do
    install -m 0644 "$theme/${variant}-small.png" "$theme_dir/${variant}-small.png"
done
for slice in "$theme"/select_*.png; do
    install -m 0644 "$slice" "$theme_dir/${slice##*/}"
done

# One family, two sizes: the menu entries at 22 and the terminal at 16. Both carry
# Latin and Arabic glyphs, so a menu entry in either script renders.
for size in 16 22; do
    grub-mkfont --name="Moalgebry" --size="$size" --output="${theme_dir}/moalgebry-${size}.pf2" "$source_font"
    if [ ! -s "${theme_dir}/moalgebry-${size}.pf2" ]; then
        echo "FATAL: grub-mkfont produced no font at size $size" >&2
        exit 1
    fi
done

# The Live ISO builds its own grub.cfg and copies the theme from
# /usr/share/grub/themes/moalgebry-grub-theme, so the same theme is installed in both
# places, with the file that tells the Live menu to use it.
live_dir="$stage/usr/share/grub/themes/moalgebry-grub-theme"
install -d "$live_dir"
install -m 0644 "$theme/theme.txt" "$live_dir/theme.txt"
install -m 0644 "$theme/theme-small.txt" "$live_dir/theme-small.txt"
for variant in background background-ar background-en; do
    install -m 0644 "$theme/${variant}-small.png" "$live_dir/${variant}-small.png"
done
install -m 0644 "$theme/background-ar.png" "$live_dir/background-ar.png"
install -m 0644 "$theme/background-en.png" "$live_dir/background-en.png"
install -m 0644 "$theme/background.png" "$live_dir/background.png"
install -m 0644 "$theme/live-grub.cfg" "$live_dir/live-grub.cfg"
for slice in "$theme"/select_*.png; do
    install -m 0644 "$slice" "$live_dir/${slice##*/}"
done
for size in 16 22; do
    install -m 0644 "${theme_dir}/moalgebry-${size}.pf2" "$live_dir/moalgebry-${size}.pf2"
done

# The font's licence travels with the font. The .pf2 is a bitmap derived from
# DejaVu Sans, which is under the Bitstream Vera licence, and its text is taken from
# the installed package rather than retyped.
font_doc=/usr/share/doc/fonts-dejavu-core/copyright
if [ -f "$font_doc" ]; then
    install -m 0644 "$font_doc" "$doc_dir/LICENSE-DejaVu"
else
    echo "FATAL: no licence text for the font at $font_doc" >&2
    exit 1
fi
cat > "$doc_dir/ATTRIBUTION" <<'TXT'
Moalgebry boot menu theme.

The background and the selected-entry bar are drawn for this image: the mark is
Moalgebry's own, and the bar is a rounded rectangle drawn by the project.

The menu font is built from DejaVu Sans, which is under the Bitstream Vera
licence. Its licence text is in LICENSE-DejaVu, copied from the installed
fonts-dejavu-core package. Nothing in this package is taken from Microsoft or
Apple, and the package contains no executable files.
TXT

cat > "$stage/DEBIAN/control" <<TXT
Package: $pkg
Version: $version
Architecture: all
Maintainer: Moalgebry <moalgebry@users.noreply.github.com>
Section: admin
Priority: optional
Description: Moalgebry boot menu theme
 The GRUB screen a person sees when there is a second system to choose from. Dark
 navy, the mark on the left, the entries on the right and a cyan bar on the
 selected one. The menu stays hidden on a normal boot; this only decides what it
 looks like when it is shown.
TXT

printf 'Installed-Size: %s\n' "$(du -sk --exclude=DEBIAN "$stage" | cut -f1)" >> "$stage/DEBIAN/control"

# One program, and it has to be executable: the script that decides which
# background and how long the menu waits. Everything else in the package is artwork
# and a font, and an executable anywhere else is a mistake.
install -d "$stage/etc/grub.d"
install -m 0755 "$theme/99_moalgebry_boot_menu" "$stage/etc/grub.d/99_moalgebry_boot_menu"
if find "$stage" -type f -perm -u+x ! -path "$stage/etc/grub.d/*" | grep -q .; then
    echo "FATAL: the package contains an executable file outside /etc/grub.d" >&2
    find "$stage" -type f -perm -u+x ! -path "$stage/etc/grub.d/*" >&2
    exit 1
fi

install -d packages
dpkg-deb --build --root-owner-group "$stage" "$out" >/dev/null
echo "built $out ($(stat -c%s "$out") bytes)"
echo "theme files: $(find "$theme_dir" -type f | wc -l)"
echo "boot menu script: $(stat -c%s "$stage/etc/grub.d/99_moalgebry_boot_menu") bytes"
