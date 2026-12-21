#!/bin/bash
set -euo pipefail

# The first boot after an install rebuilds the dynamic linker cache: 13.1 seconds
# on BIOS and 12.6 on UEFI in the last measurement, and the second largest item in
# the boot after snap seeding.
#
# It does that because systemd decides /etc is older than /usr. ldconfig.service
# carries ConditionNeedsUpdate=|/etc and ConditionFileNotEmpty=|!/etc/ld.so.cache,
# and systemd-update-done.service writes /etc/.updated to record that the
# difference has been dealt with. This image shipped neither marker, so the first
# boot scanned 6402 files in /usr/lib/x86_64-linux-gnu (1.66 GB) and then wrote the
# marker itself - work the build had already done and thrown away.
#
# So the work is done here, once, and recorded the way systemd records it: ldconfig
# runs against the finished tree and /etc/.updated and /var/.updated are written
# with a time later than every file in /usr. Nothing is masked and no unit is
# disabled: ldconfig.service stays enabled and runs at any later boot where /etc
# really has changed, which is exactly when it is needed.
#
# What is given up: if a library is placed somewhere under /etc/ld.so.conf.d by
# hand, outside dpkg, without running ldconfig, the shipped cache will not know
# about it until the next /etc update. dpkg itself runs ldconfig on every package
# that installs a library, so the normal route is unaffected.

if ! command -v ldconfig >/dev/null 2>&1; then
    print_error "ldconfig is missing, so the linker cache cannot be built at build time"
    exit 1
fi

# -X: update the cache only, do not touch the symlinks in the library directories.
# That is what the boot-time unit runs, so the cache this writes is the cache that
# boot would have written.
ldconfig -X
cache=/etc/ld.so.cache
if [ ! -s "$cache" ]; then
    print_error "the linker cache was not written at $cache"
    exit 1
fi

# Written last, after every other file the build installs, so their times are older.
: > /etc/.updated
: > /var/.updated
for marker in /etc/.updated /var/.updated; do
    if [ ! -e "$marker" ]; then
        print_error "$marker was not written, so the first boot will still rebuild what the build already built"
        exit 1
    fi
done
printf 'linker cache: %s bytes, marked /etc and /var up to date at %s\n' \
    "$(stat -c%s "$cache")" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
print_ok "Built the linker cache at build time; the first boot will not rebuild it"
