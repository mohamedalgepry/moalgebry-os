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
install -m 0644 "$here/package/usr/share/plymouth/themes/moalgebry/logo.png" \
    "$here/package/usr/share/plymouth/themes/moalgebry/spinner.png" \
    "$here/package/usr/share/plymouth/themes/moalgebry/moalgebry.plymouth" \
    "$here/package/usr/share/plymouth/themes/moalgebry/moalgebry.script" \
    "$plymouth_theme/"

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
cat > /etc/dracut.conf.d/50-moalgebry-plymouth.conf <<'DRACUT'
add_dracutmodules+=" plymouth "
install_items+=" /usr/share/plymouth/themes/moalgebry/moalgebry.plymouth /usr/share/plymouth/themes/moalgebry/moalgebry.script /usr/share/plymouth/themes/moalgebry/logo.png /usr/share/plymouth/themes/moalgebry/spinner.png "
DRACUT

grub_theme=/boot/grub/themes/moalgebry
install -d -m 0755 "$grub_theme"
install -m 0644 "$here/package/boot/grub/themes/moalgebry/"*.png "$grub_theme/"
install -m 0644 "$here/package/boot/grub/themes/moalgebry/theme.txt" "$grub_theme/"

# The boot menu's settings live in a drop-in rather than in the packaged
# /etc/default/grub, so the distribution's own file stays as it shipped.
install -d -m 0755 /etc/default/grub.d
cat > /etc/default/grub.d/50-moalgebry.cfg <<'GRUBDEFAULTS'
# Our boot menu, and the rule that it only appears when there is a reason:
# another operating system on the disk, or a key held down.
GRUB_THEME="/boot/grub/themes/moalgebry/theme.txt"
GRUB_TIMEOUT=0
GRUB_TIMEOUT_STYLE=hidden
GRUBDEFAULTS

install -m 0755 "$here/files/99_moalgebry_timeout" /etc/grub.d/99_moalgebry_timeout

for file in "$plymouth_theme/moalgebry.plymouth" "$plymouth_theme/moalgebry.script" \
            "$plymouth_theme/logo.png" "$plymouth_theme/spinner.png" \
            "$grub_theme/theme.txt" "$grub_theme/background.png" \
            /etc/plymouth/plymouthd.conf /etc/grub.d/99_moalgebry_timeout; do
    test -s "$file" || { print_error "missing $file"; exit 1; }
done

judge "Install the Moalgebry boot appearance"
