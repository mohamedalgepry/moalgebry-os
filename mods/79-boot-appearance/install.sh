#!/bin/bash
set -e
set -o pipefail
set -u

# The screens before the desktop: the boot loader's menu and the splash. Both are
# ours, and both were invisible before this mod: the splash had no theme the
# initramfs knew about, so the screen was black from the kernel to the greeter,
# and the boot menu was the blue text box the boot loader ships with.
#
# Numbered before 80-dracut-live-image on purpose: the live image's initrd is
# built there, and it can only carry a Plymouth theme that is already installed.
print_ok "Installing the Moalgebry boot appearance..."

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

plymouth_theme=/usr/share/plymouth/themes/moalgebry
install -d -m 0755 "$plymouth_theme"
install -m 0644 "$here/package/usr/share/plymouth/themes/moalgebry/"*.png "$plymouth_theme/"
install -m 0644 "$here/package/usr/share/plymouth/themes/moalgebry/moalgebry.plymouth" "$plymouth_theme/"

# Plymouth's own configuration: our theme, and no delay before it is on screen.
install -d -m 0755 /etc/plymouth
cat > /etc/plymouth/plymouthd.conf <<'PLYMOUTH'
[Daemon]
Theme=moalgebry
ShowDelay=0
DeviceTimeout=8
PLYMOUTH

# This image builds initrds with dracut. Dracut only carries the pieces it is told
# about, and a theme whose files are missing draws nothing at all, which is
# exactly the black screen this mod is here to remove.
install -d -m 0755 /etc/dracut.conf.d
plymouth_items="$plymouth_theme/moalgebry.plymouth"
for file in "$plymouth_theme"/*.png; do
    plymouth_items="$plymouth_items $file"
done
{
    echo 'add_dracutmodules+=" plymouth "'
    echo "install_items+=\" $plymouth_items \""
} > /etc/dracut.conf.d/50-moalgebry-plymouth.conf

# The boot menu theme is a package of its own: a person can see what it is and where
# it came from, and the same files are installed here and on a machine that installs
# it later. The archive route is the shipped one; the copy in the tree is the
# fallback for a build with no archive configured.
grub_theme=/boot/grub/themes/moalgebry
grub_theme_package=moalgebry-grub-theme
# The copy in the tree comes first, and not as a fallback: this mod runs before
# 88-moalgebry-repo, which is what adds our archive to apt, so an install from the
# archive here cannot find the package and the whole image build stops. The files are
# the same ones; the archive route is tried after, for a build that carries no copy.
if compgen -G "/root/packages/${grub_theme_package}_*.deb" >/dev/null; then
    print_ok "Installing $grub_theme_package from the copy in the tree..."
    dpkg -i /root/packages/${grub_theme_package}_*.deb
    judge "Install the boot menu theme from the tree"
elif [ -n "${MOALGEBRY_REPO_URL:-}" ]; then
    print_ok "Installing $grub_theme_package from our own archive..."
    apt install -y "$grub_theme_package"
    judge "Install the boot menu theme from the archive"
else
    print_error "no $grub_theme_package package available"
    exit 1
fi

# The boot menu's settings live in a drop-in rather than in the packaged
# /etc/default/grub, so the distribution's own file stays as it shipped.
install -d -m 0755 /etc/default/grub.d
cat > /etc/default/grub.d/50-moalgebry.cfg <<'GRUBDEFAULTS'
# Our boot menu, and the rule that it only appears when there is a reason:
# another operating system on the disk, or a key held down.
GRUB_THEME="/boot/grub/themes/moalgebry/theme.txt"
# Straight through on a normal boot. GRUB_RECORDFAIL_TIMEOUT is the recovery
# window after a boot that did not finish: five seconds, not the distribution's
# thirty, because thirty seconds of menu on a machine that is working is exactly
# what people complain about.
GRUB_TIMEOUT=0
GRUB_TIMEOUT_STYLE=hidden
GRUB_RECORDFAIL_TIMEOUT=5
# The menu is drawn at a size it was designed at, and falls back through the sizes a
# screen is likely to have rather than to whatever the firmware picked. gfxpayload=keep
# hands the same mode to the kernel, so the splash is not a different resolution from
# the menu that came before it.
GRUB_GFXMODE=1920x1080,1280x720,auto
GRUB_GFXPAYLOAD_LINUX=keep
GRUBDEFAULTS

# A test can ask for one size exactly, so the same image can be booted at 1024x768
# and at 1920x1080 and the two menus compared. The firmware's own mode is only a
# hint - virtio-vga's xres/yres did not hold GRUB to 1024x768 in the test machine -
# so the size a design is judged at is asked for here, where GRUB reads it.
if [ -n "${MOALGEBRY_CI_GFXMODE:-}" ]; then
    sed -i "s|^GRUB_GFXMODE=.*|GRUB_GFXMODE=${MOALGEBRY_CI_GFXMODE}|" /etc/default/grub.d/50-moalgebry.cfg
fi

# GRUB can only draw text in a font it has loaded, and a theme that names a font
# nobody loaded is dropped whole. The font that ships with GRUB is copied where GRUB
# looks for fonts at boot.
if [ -f /usr/share/grub/unicode.pf2 ]; then
    install -D -m 0644 /usr/share/grub/unicode.pf2 /boot/grub/fonts/unicode.pf2
fi

# The script that decides the language of the boot screen, how long its menu waits
# and which theme it draws comes with the package, so there is one owner of those
# decisions rather than two scripts writing the same lines.

for file in "$plymouth_theme/moalgebry.plymouth" "$plymouth_theme/progress-0001.png" \
            "$plymouth_theme/animation-0001.png" "$plymouth_theme/throbber-0001.png" \
            "$plymouth_theme/entry.png" "$plymouth_theme/bullet.png" "$plymouth_theme/lock.png" \
            "$grub_theme/theme.txt" "$grub_theme/background.png" \
            /etc/plymouth/plymouthd.conf /etc/grub.d/99_moalgebry_boot_menu; do
    test -s "$file" || { print_error "missing $file"; exit 1; }
done

judge "Install the Moalgebry boot appearance"
