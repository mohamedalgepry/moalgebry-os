#!/bin/sh
# The vendor printer drivers, ticked on the Drivers page.
#
# CUPS itself is in the image already: a modern driverless printer needs nothing
# more. This is for the older ones, whose makers' drivers live in the archive.
set -eu
export DEBIAN_FRONTEND=noninteractive
echo 'moalgebry-printers: installing the vendor printer drivers'
packages="hplip printer-driver-brlaser printer-driver-c2esp printer-driver-gutenprint printer-driver-all"
if ! apt-get install -y --no-install-recommends $packages; then
    echo 'moalgebry-printers: the printer drivers did not install'
    exit 1
fi
echo 'moalgebry-printers: printer drivers installed'
