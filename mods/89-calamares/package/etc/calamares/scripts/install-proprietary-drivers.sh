#!/bin/sh
# The same rootfs that booted the live image was unpacked into this target.
# Install the helper from that rootfs without asking an external archive.
set -eu
payload=/var/cache/moalgebry-installer/moalgebry-proprietary-drivers.deb
dpkg -i "$payload"
echo 'moalgebry-drivers: helper installed from ISO'
/usr/lib/moalgebry-proprietary-drivers/install
