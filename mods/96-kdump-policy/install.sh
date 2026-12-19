#!/bin/bash
set -euo pipefail

ci=/root/moalgebry-ci.env
if grep -qsx 'MOALGEBRY_CI_INSTALL=1' "$ci" && grep -qsx 'MOALGEBRY_CI_KEEP_KDUMP=1' "$ci"; then
    dpkg-query -W -f='${Status}' kdump-tools | grep -qx 'install ok installed'
    print_ok "Retained kdump-tools in this test-only comparison image"
    exit 0
fi

# Ubuntu's desktop dependency set can pull this in. Run after the other image
# mods so it does not return later in this build. Never autoremove or permit
# the package solver to remove another package as collateral.
if dpkg-query -W -f='${db:Status-Abbrev}' kdump-tools 2>/tmp/moalgebry-kdump-query.err | grep -q .; then
    plan=$(apt-get -s --no-auto-remove purge kdump-tools)
    printf '%s\n' "$plan"
    if printf '%s\n' "$plan" | awk '$1=="Inst" || (($1=="Purg" || $1=="Remv") && $2!="kdump-tools") {found=1} END {exit !found}'; then
        print_error "Refusing kdump-tools purge because APT would also change other packages"
        exit 1
    fi
    apt-get -y --no-auto-remove purge kdump-tools
fi
if [ "$(dpkg-query -W -f='${Status}' kdump-tools 2>/dev/null || true)" = 'install ok installed' ]; then
    print_error "kdump-tools is still installed"
    exit 1
fi
print_ok "Verified kdump-tools is absent from the shipped image"
