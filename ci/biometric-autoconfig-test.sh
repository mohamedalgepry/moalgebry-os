#!/usr/bin/env bash
# Exercise the biometric auto-configuration without any hardware.
#
# The point of the script under test is a decision about hardware that is not in
# this runner, so the hardware is faked: a stub for the fingerprint daemon's device
# list and a stub for the camera detector, both answering what a case needs. Every
# case checks the two things that matter - what ended up in the PAM stack, and
# whether the password is still in it.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

autoconfig=mods/92-biometrics/files/moalgebry-biometric-autoconfig
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

# A stack shaped like Ubuntu's: comments, a pam_unix line, and a pam_deny tail.
make_pam() {
    cat > "$1" <<'PAM'
# here are the per-package modules (the "Primary" block)
auth	[success=1 default=ignore]	pam_unix.so nullok
# here's the fallback if no module succeeds
auth	requisite			pam_deny.so
auth	required			pam_permit.so
PAM
}

stub_fprintd() {  # $1 = directory, $2 = output
    printf '#!/bin/sh\nprintf "%%s\\n" "%s"\n' "$2" > "$1/fprintd-list"
    chmod +x "$1/fprintd-list"
}

stub_camera() {  # $1 = directory, $2 = ir output, $3 = any output
    cat > "$1/ir-camera" <<CAM
#!/bin/sh
case "\$1" in
    --any) [ -n "$3" ] && echo "$3" ;;
    *)     [ -n "$2" ] && echo "$2" ;;
esac
exit 0
CAM
    chmod +x "$1/ir-camera"
}

run_case() {  # name, reader-output, ir, any, expect-fprintd, expect-howdy, expect-face-state
    local name=$1 reader=$2 ir=$3 any=$4 want_fp=$5 want_howdy=$6 want_state=$7
    local dir="$work/$name"
    mkdir -p "$dir/pam" "$dir/var"
    make_pam "$dir/pam/common-auth"
    stub_fprintd "$dir" "$reader"
    stub_camera "$dir" "$ir" "$any"
    # The face package is not installed in this runner, so dpkg is stubbed too: a
    # case that expects face sign-in is a case where the package is there.
    mkdir -p "$dir/bin"
    printf '#!/bin/sh\ncase "$*" in *moalgebry-face-unlock*) exit 0 ;; esac\nexit 1\n' > "$dir/bin/dpkg"
    chmod +x "$dir/bin/dpkg"

    PATH="$dir/bin:$PATH" \
    MOALGEBRY_PAM_FILE="$dir/pam/common-auth" \
    MOALGEBRY_STATE_FILE="$dir/var/state.json" \
    MOALGEBRY_FPRINTD_LIST="$dir/fprintd-list" \
    MOALGEBRY_IR_CAMERA="$dir/ir-camera" \
    MOALGEBRY_ACCOUNT=tester \
        sh "$autoconfig" > "$dir/log" 2>&1
    local rc=$?

    local stack
    stack=$(grep -v '^#' "$dir/pam/common-auth" | grep -v '^$')
    local ok=1
    [ $rc -eq 0 ] || { echo "  the script exited $rc"; ok=0; }
    if [ "$want_fp" = yes ]; then
        printf '%s' "$stack" | grep -q 'pam_fprintd' || { echo "  no pam_fprintd line"; ok=0; }
    else
        printf '%s' "$stack" | grep -q 'pam_fprintd' && { echo "  a pam_fprintd line was added with no reader"; ok=0; }
    fi
    if [ "$want_howdy" = yes ]; then
        printf '%s' "$stack" | grep -q 'pam_howdy' || { echo "  no pam_howdy line"; ok=0; }
    else
        printf '%s' "$stack" | grep -q 'pam_howdy' && { echo "  a pam_howdy line was added without an infrared camera"; ok=0; }
    fi
    printf '%s' "$stack" | grep -q 'pam_unix' || { echo "  the password module is gone"; ok=0; }
    # Order: every biometric line must come before pam_unix.
    if printf '%s' "$stack" | awk '/pam_fprintd|pam_howdy/{b=NR} /pam_unix/{u=NR} END{exit !(u && (!b || b < u))}'; then :; else
        echo "  a biometric line is after the password"; ok=0
    fi
    local state
    state=$(python3 -c "import json,sys;print(json.load(open('$dir/var/state.json'))['face'])" 2>/dev/null || echo "unreadable")
    [ "$state" = "$want_state" ] || { echo "  face state is '$state', wanted '$want_state'"; ok=0; }

    if [ $ok -eq 1 ]; then
        echo "PASS $name"
    else
        echo "FAIL $name"
        sed 's/^/    /' "$dir/log"
        sed 's/^/    stack: /' <<< "$stack"
        failures=$((failures + 1))
    fi
}

echo "=== biometric auto-configuration ==="
run_case reader-and-ir    "Device at /dev/fprintd/0" "/dev/video2" "/dev/video0 /dev/video2" yes yes enabled
run_case reader-only      "Device at /dev/fprintd/0" "" ""                            yes no  absent
run_case ir-only          "No devices available"      "/dev/video2" "/dev/video0 /dev/video2" no yes enabled
run_case colour-camera    "No devices available"      "" "/dev/video0"                 no  no  disabled
run_case nothing          "No devices available"      "" ""                            no  no  absent

# Removing the hardware has to remove the line: the same machine, run twice.
echo "=== the line follows the hardware ==="
dir="$work/follow"
mkdir -p "$dir/pam" "$dir/var"
make_pam "$dir/pam/common-auth"
stub_fprintd "$dir" "Device at /dev/fprintd/0"
stub_camera "$dir" "/dev/video2" "/dev/video0 /dev/video2"
run_once() {
    MOALGEBRY_PAM_FILE="$dir/pam/common-auth" MOALGEBRY_STATE_FILE="$dir/var/state.json" \
    MOALGEBRY_FPRINTD_LIST="$dir/fprintd-list" MOALGEBRY_IR_CAMERA="$dir/ir-camera" \
    MOALGEBRY_ACCOUNT=tester sh "$autoconfig" > "$dir/log" 2>&1
}
run_once
grep -q 'pam_fprintd' "$dir/pam/common-auth" || { echo "FAIL the line was not added"; failures=$((failures + 1)); }
stub_fprintd "$dir" "No devices available"
stub_camera "$dir" "" ""
run_once
if grep -q 'pam_fprintd\|pam_howdy' "$dir/pam/common-auth"; then
    echo "FAIL the lines survived the hardware being removed"; failures=$((failures + 1))
else
    echo "PASS the lines go away with the hardware"
fi
grep -q 'pam_unix' "$dir/pam/common-auth" || { echo "FAIL the password module was lost"; failures=$((failures + 1)); }
if grep -q 'moalgebry-biometric' "$dir/pam/common-auth"; then
    echo "FAIL a marker block was left behind"; failures=$((failures + 1))
fi

# One block, not two. A second boot runs the same setup again, and an earlier
# version (212f9b8) wrote the fingerprint line twice; that is counted here rather
# than assumed from the code.
echo "=== run twice with a reader present ==="
dir="$work/twice"
mkdir -p "$dir/pam" "$dir/var" "$dir/bin"
printf '#!/bin/sh\nexit 1\n' > "$dir/bin/dpkg"; chmod +x "$dir/bin/dpkg"
make_pam "$dir/pam/common-auth"
stub_fprintd "$dir" "Device at /dev/fprintd/0"
stub_camera "$dir" "" ""
run_twice() {
    PATH="$dir/bin:$PATH" MOALGEBRY_PAM_FILE="$dir/pam/common-auth" \
    MOALGEBRY_STATE_FILE="$dir/var/state.json" MOALGEBRY_FPRINTD_LIST="$dir/fprintd-list" \
    MOALGEBRY_IR_CAMERA="$dir/ir-camera" MOALGEBRY_ACCOUNT=tester \
        sh "$autoconfig" > "$dir/log" 2>&1
}
run_twice
run_twice
begins=$(grep -c '^# moalgebry-biometric begin$' "$dir/pam/common-auth" || true)
ends=$(grep -c '^# moalgebry-biometric end$' "$dir/pam/common-auth" || true)
lines=$(grep -c 'pam_fprintd' "$dir/pam/common-auth" || true)
if [ "$begins" = 1 ] && [ "$ends" = 1 ] && [ "$lines" = 1 ]; then
    echo "PASS two runs leave one block and one fingerprint line"
else
    echo "FAIL two runs left begins=$begins ends=$ends fingerprint-lines=$lines"; failures=$((failures + 1))
fi
if grep -q 'pam_unix' "$dir/pam/common-auth"; then
    echo "PASS the password module survived both runs"
else
    echo "FAIL the password module was lost"; failures=$((failures + 1))
fi
if awk '/pam_fprintd/{f=NR} /pam_unix/{u=NR} END{exit !(f && u && f < u)}' "$dir/pam/common-auth"; then
    echo "PASS the fingerprint line is still before the password after both runs"
else
    echo "FAIL the fingerprint line is not before the password after both runs"; failures=$((failures + 1))
fi

# A PAM file that is not the one this expects must be left exactly as it is, and
# the script must still exit 0: it runs before the greeter, and a machine that cannot
# be signed into is a worse outcome than a biometric that is not set up.
echo "=== a stack it does not recognise ==="
dir="$work/odd"
mkdir -p "$dir/pam" "$dir/var" "$dir/bin"
printf '#!/bin/sh\nexit 1\n' > "$dir/bin/dpkg"; chmod +x "$dir/bin/dpkg"
stub_fprintd "$dir" "Device at /dev/fprintd/0"
stub_camera "$dir" "/dev/video2" "/dev/video0"
printf '# a PAM file from somewhere else\nauth required pam_echo.so\n' > "$dir/pam/common-auth"
before=$(cat "$dir/pam/common-auth")
PATH="$dir/bin:$PATH" MOALGEBRY_PAM_FILE="$dir/pam/common-auth" \
MOALGEBRY_STATE_FILE="$dir/var/state.json" MOALGEBRY_FPRINTD_LIST="$dir/fprintd-list" \
MOALGEBRY_IR_CAMERA="$dir/ir-camera" MOALGEBRY_ACCOUNT=tester \
    sh "$autoconfig" > "$dir/log" 2>&1
rc=$?
if [ "$before" = "$(cat "$dir/pam/common-auth")" ] && [ $rc -eq 0 ]; then
    echo "PASS an unrecognised stack is left untouched, and the exit is 0"
else
    echo "FAIL an unrecognised stack was touched, or the exit was $rc"; failures=$((failures + 1))
fi

dir="$work/missing"
mkdir -p "$dir/pam" "$dir/var" "$dir/bin"
printf '#!/bin/sh\nexit 1\n' > "$dir/bin/dpkg"; chmod +x "$dir/bin/dpkg"
stub_fprintd "$dir" "Device at /dev/fprintd/0"
stub_camera "$dir" "" ""
PATH="$dir/bin:$PATH" MOALGEBRY_PAM_FILE="$dir/pam/common-auth" \
MOALGEBRY_STATE_FILE="$dir/var/state.json" MOALGEBRY_FPRINTD_LIST="$dir/fprintd-list" \
MOALGEBRY_IR_CAMERA="$dir/ir-camera" MOALGEBRY_ACCOUNT=tester \
    sh "$autoconfig" > "$dir/log" 2>&1
rc=$?
if [ ! -f "$dir/pam/common-auth" ] && [ $rc -eq 0 ]; then
    echo "PASS a missing stack is not created, and the exit is 0"
else
    echo "FAIL a missing stack was created, or the exit was $rc"; failures=$((failures + 1))
fi

echo
if [ "$failures" -gt 0 ]; then
    echo "RESULT: $failures case(s) failed"
    exit 1
fi
echo "RESULT: the PAM stack follows the hardware, and the password is in it every time"
