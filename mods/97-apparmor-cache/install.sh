#!/bin/bash
set -euo pipefail

# AppArmor compiles its text policy into a binary cache on every boot, and on this
# image that is the largest single item in the boot: 40.9 seconds on BIOS and 43.3
# on UEFI. The policy does not change between boots, so it is compiled here, once,
# at build time, and shipped in the image. Booting still loads the same policy into
# the kernel; only the compile step is skipped. AppArmor stays enabled and
# enforcing: nothing about the policy or its confinement changes.

if ! command -v apparmor_parser >/dev/null 2>&1; then
    print_error "apparmor_parser is missing, so the policy cache cannot be built"
    exit 1
fi

# Where the parser keeps its cache. Ubuntu has moved this directory before, so it
# is read from the parser's own configuration instead of assumed.
cache_loc=$(awk '$1=="cache-loc" {print $2}' /etc/apparmor/parser.conf 2>/dev/null | tail -1)
cache_loc=${cache_loc:-/etc/apparmor.d/cache}
mkdir -p "$cache_loc"

# write-cache has to be on, or the parser compiles the policy and throws the result
# away, which is exactly the boot cost this mod exists to remove.
if ! grep -qs '^[[:space:]]*write-cache' /etc/apparmor/parser.conf 2>/dev/null; then
    printf 'write-cache\n' >> /etc/apparmor/parser.conf
fi
if ! grep -qs '^[[:space:]]*cache-loc' /etc/apparmor/parser.conf 2>/dev/null; then
    printf 'cache-loc %s\n' "$cache_loc" >> /etc/apparmor/parser.conf
fi

mapfile -t profiles < <(find /etc/apparmor.d -maxdepth 1 -type f | sort)
if [ "${#profiles[@]}" -eq 0 ]; then
    print_error "no AppArmor profiles were found to compile"
    exit 1
fi

# The parser refuses to write a cache when it cannot read the kernel's policy
# features ("Cache read/write disabled: interface file missing"), which is what a
# bare chroot looks like. The build runs as root on the runner, so the interface is
# mounted first; without it the compile still succeeds but the result is thrown
# away, which is the boot cost this mod exists to remove.
if [ ! -r /sys/kernel/security/apparmor/features ]; then
    mkdir -p /sys/kernel/security
    mount -t securityfs securityfs /sys/kernel/security 2>/dev/null || true
fi
if [ -r /sys/kernel/security/apparmor/features ]; then
    printf 'AppArmor: policy features readable at /sys/kernel/security/apparmor/features\n'
else
    printf 'AppArmor: policy features are NOT readable; the parser will not write a cache\n'
fi

# -Q: do not load anything into the kernel; there is no running kernel here.
# -T: do not read a cache, compile from the shipped policy.
# -W: write the result to the cache, which is the whole point.
compiled=0
failed=0
for profile in "${profiles[@]}"; do
    if apparmor_parser -QTW "$profile" >/tmp/moalgebry-apparmor.log 2>&1; then
        compiled=$((compiled + 1))
    else
        failed=$((failed + 1))
    fi
done

cached=$(find "$cache_loc" -type f 2>/dev/null | wc -l)
printf 'AppArmor: %s profiles compiled, %s failed, %s cache files in %s\n' \
    "$compiled" "$failed" "$cached" "$cache_loc"
if [ "$cached" -eq 0 ]; then
    print_error "the AppArmor cache is empty after compiling, so every boot would still compile the policy"
    exit 1
fi
if [ "$compiled" -eq 0 ]; then
    print_error "no AppArmor profile compiled, so the cache cannot be trusted"
    exit 1
fi
print_ok "Compiled the AppArmor policy cache at build time"
