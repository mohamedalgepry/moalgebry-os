#!/bin/bash
set -euo pipefail

# plymouth-quit-wait.service is ordered before multi-user.target and does nothing
# but wait for the splash to finish exiting, so every unit that wants
# graphical.target waits behind the animation: 36.1 seconds of the boot in the last
# measurement, the largest item left after the AppArmor cache. It is masked here,
# which takes it out of the boot transaction. plymouth-quit.service still runs and
# still ends the splash, so the splash itself is unchanged; what goes away is a
# wait that only ever delays the desktop.

unit=plymouth-quit-wait.service
mask=/etc/systemd/system/$unit

if [ ! -e "/usr/lib/systemd/system/$unit" ] && [ ! -e "/lib/systemd/system/$unit" ]; then
    print_ok "$unit is not in this image; nothing to take out of the boot"
    exit 0
fi

ln -sf /dev/null "$mask"
if [ ! -L "$mask" ]; then
    print_error "could not mask $unit"
    exit 1
fi

# Say what the boot will actually do with it, so a frame of a stuck splash is not
# mistaken for a masking mistake.
state=$(systemctl is-enabled "$unit" 2>&1 || true)
printf 'plymouth-quit-wait: %s (masked at %s)\n' "$state" "$mask"
print_ok "Took plymouth-quit-wait out of the boot transaction; the splash is unchanged"
