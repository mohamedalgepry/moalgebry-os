#!/bin/bash
set -e
set -o pipefail
set -u

# Signing in with a fingerprint, and the ground face sign-in stands on.
#
# The password is the one way in that must never stop working. Everything here is
# stacked in front of it and none of it replaces it: fprintd's PAM module answers
# "ignore" when there is no reader or no enrolled print, and pam_unix is still
# after it, so a machine with no fingerprint hardware signs in exactly as it did
# before this module existed.
print_ok "Installing the fingerprint stack..."
apt update
# fprintd is the daemon, libpam-fprintd is the PAM module and its pam-auth-update
# profile. Both are in the Ubuntu archive for this release; the PAM module is
# version 1.94.5-4 in resolute.
apt install -y --no-install-recommends fprintd libpam-fprintd
for tool in fprintd-list fprintd-enroll; do
    command -v "$tool" >/dev/null || {
        print_error "$tool is missing: the fingerprint stack is not usable"
        exit 1
    }
done
judge "Install the fingerprint stack"

# GDM asks for a fingerprint on its own once fprintd is running and the account has
# an enrolled print; there is no greeter setting to turn on. What has to exist is
# the PAM profile, and pam-auth-update is what writes it into common-auth.
print_ok "Putting fingerprint in front of the password in PAM..."
DEBIAN_FRONTEND=noninteractive pam-auth-update --enable fprintd >/dev/null 2>&1 || true
if ! grep -qs 'pam_fprintd' /etc/pam.d/common-auth; then
    # pam-auth-update runs here inside a chroot with no debconf front end, and it
    # can decline to do anything. The line it would have written is written here
    # instead, above the password module, so a reader on a real machine is offered
    # before the password rather than never.
    print_warn "pam-auth-update did not write the fprintd entry; writing it directly"
    if grep -q '^auth.*pam_unix\.so' /etc/pam.d/common-auth; then
        sed -i '0,/^\(auth[[:space:]].*pam_unix\.so\)/s//auth\t[success=end default=ignore]\tpam_fprintd.so max-tries=3 timeout=10\n\1/' \
            /etc/pam.d/common-auth
    else
        print_error "common-auth has no pam_unix line: this is not the PAM stack expected"
        exit 1
    fi
fi
if grep -qs 'pam_fprintd' /etc/pam.d/common-auth; then
    print_ok "pam_fprintd is in common-auth"
else
    print_error "pam_fprintd is not in common-auth: fingerprint sign-in would never be offered"
    exit 1
fi
# The order is the whole point: the biometric module has to be tried before the
# password prompt, and the password module has to still be there after it.
if awk '/pam_fprintd/{f=NR} /pam_unix/{u=NR} END{exit !(f && u && f < u)}' /etc/pam.d/common-auth; then
    print_ok "order is fingerprint first, password after"
else
    print_error "the PAM stack does not try the fingerprint before the password, or the password is gone"
    grep -v '^#' /etc/pam.d/common-auth | grep -v '^$' >&2
    exit 1
fi
judge "Put fingerprint in front of the password in PAM"

# The status script the owner asked for: it says what hardware this machine has,
# what is enrolled, what the PAM stack does, and whether the password still works.
print_ok "Installing the biometric status report..."
install -m 0755 "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/files/moalgebry-biometric-status" \
    /usr/local/bin/moalgebry-biometric-status
judge "Install the biometric status report"

# A first-boot report, so the answer to "what does this machine support" is in the
# journal on the installed system without anyone having to think to ask.
cat > /etc/systemd/system/moalgebry-biometric-status.service <<'UNIT'
[Unit]
Description=Moalgebry biometric status
After=multi-user.target
Wants=multi-user.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/moalgebry-biometric-status
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
UNIT
install -d /etc/systemd/system/multi-user.target.wants
ln -sf /etc/systemd/system/moalgebry-biometric-status.service \
    /etc/systemd/system/multi-user.target.wants/moalgebry-biometric-status.service
judge "Report biometric support at boot"

# The setup follows the hardware: it runs at boot and again whenever a camera or a
# reader is plugged in or taken away, and it only ever touches a block it owns. The
# password line is checked before the file is kept, so a bad edit is thrown away
# rather than locking the machine's owner out.
print_ok "Installing the biometric auto-configuration..."
install -m 0755 "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/files/moalgebry-biometric-autoconfig" \
    /usr/local/bin/moalgebry-biometric-autoconfig
judge "Install the biometric auto-configuration"

cat > /etc/systemd/system/moalgebry-biometric-autoconfig.service <<'UNIT'
[Unit]
Description=Set up biometric sign-in from the hardware this machine has
# Before the greeter, because the answer decides what the greeter offers; and no
# default dependencies, because this has to run on every boot, not only when
# something asked for multi-user.
DefaultDependencies=no
After=local-fs.target
Before=display-manager.service

[Service]
Type=oneshot
# A camera appears as several video nodes in the same second, and a reader can
# arrive with a hub full of other devices. Waiting before looking means the answer is
# decided once, after the hardware has finished arriving, instead of once per event:
# a start request that arrives while this is already starting is ignored by systemd.
ExecStartPre=/bin/sleep 5
ExecStart=/usr/local/bin/moalgebry-biometric-autoconfig
# Not RemainAfterExit: this unit has to be able to run again when the hardware
# changes, which is the whole point of the udev rule below.
TimeoutStartSec=60

[Install]
WantedBy=sysinit.target
UNIT
ln -sf /etc/systemd/system/moalgebry-biometric-autoconfig.service \
    /etc/systemd/system/sysinit.target.wants/moalgebry-biometric-autoconfig.service

# A reader or a camera plugged in after the machine started is the same question
# asked later, so the same unit runs again instead of waiting for a reboot.
cat > /etc/udev/rules.d/70-moalgebry-biometric.rules <<'UDEV'
ACTION=="add|remove", SUBSYSTEM=="video4linux", TAG+="systemd", ENV{SYSTEMD_WANTS}="moalgebry-biometric-autoconfig.service"
ACTION=="add|remove", SUBSYSTEM=="usb", TAG+="systemd", ENV{SYSTEMD_WANTS}="moalgebry-biometric-autoconfig.service"
UDEV
judge "Set up biometric sign-in from the hardware present"
