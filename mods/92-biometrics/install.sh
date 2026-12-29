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
# an enrolled print; there is no greeter setting to turn on. What has to exist is the
# PAM line, and the line is written here as a block this image owns:
#
#   # moalgebry-biometric begin
#   auth	[success=end default=ignore]	pam_fprintd.so max-tries=3 timeout=10
#   # moalgebry-biometric end
#
# The same block is what /usr/local/bin/moalgebry-biometric-autoconfig writes at boot
# from the hardware it finds, and it replaces this one rather than adding a second.
# pam-auth-update is not used: it writes its own unmarked line, and then the machine
# has two fingerprint entries - one the hardware-driven step cannot take away when the
# reader is unplugged, and one it can. One owner, one block.
print_ok "Putting fingerprint in front of the password in PAM..."
pam_file=/etc/pam.d/common-auth
if [ ! -f "$pam_file" ]; then
    print_error "$pam_file does not exist: this is not the PAM stack expected"
    exit 1
fi
if ! grep -q 'pam_unix' "$pam_file"; then
    print_error "$pam_file has no pam_unix line: this is not the PAM stack expected"
    exit 1
fi
cp -f "$pam_file" "$pam_file.moalgebry-backup" 2>/dev/null || true
# Anything an earlier version left behind is taken out first, so this runs on an
# image that already has the stack and on one that has never had it.
awk '/^# moalgebry-biometric begin$/{skip=1} skip&&/^# moalgebry-biometric end$/{skip=0;next} !skip' \
    "$pam_file" > "$pam_file.moalgebry-tmp"
awk '
    BEGIN { done = 0 }
    !done && /^auth/ {
        print "# moalgebry-biometric begin"
        print "auth\t[success=end default=ignore]\tpam_fprintd.so max-tries=3 timeout=10"
        print "# moalgebry-biometric end"
        done = 1
    }
    { print }
' "$pam_file.moalgebry-tmp" > "$pam_file.moalgebry-new"
# The password has to survive this. If the edited stack lost pam_unix, the edit is
# thrown away and the original file is left exactly as it was.
if grep -q 'pam_unix' "$pam_file.moalgebry-new" && grep -q 'pam_fprintd' "$pam_file.moalgebry-new"; then
    mv "$pam_file.moalgebry-new" "$pam_file"
else
    print_error "the edited stack lost the password module or the fingerprint line; leaving $pam_file alone"
    rm -f "$pam_file.moalgebry-new" "$pam_file.moalgebry-tmp"
    exit 1
fi
rm -f "$pam_file.moalgebry-tmp"
if grep -qs 'pam_fprintd' "$pam_file"; then
    print_ok "pam_fprintd is in common-auth"
else
    print_error "pam_fprintd is not in common-auth: fingerprint sign-in would never be offered"
    exit 1
fi
# The order is the whole point: the biometric module has to be tried before the
# password prompt, and the password module has to still be there after it.
if awk '/pam_fprintd/{f=NR} /pam_unix/{u=NR} END{exit !(f && u && f < u)}' "$pam_file"; then
    print_ok "order is fingerprint first, password after"
else
    print_error "the PAM stack does not try the fingerprint before the password, or the password is gone"
    grep -v '^#' "$pam_file" | grep -v '^$' >&2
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
