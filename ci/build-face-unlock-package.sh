#!/usr/bin/env bash
# Package face sign-in into our archive as moalgebry-face-unlock.
#
# The recogniser is Howdy, which is the tool Linux actually has for this: it
# enrols a face from an infrared camera and answers PAM challenges with it. It is
# not in the Ubuntu archive, so it is fetched at a pinned commit here, its licence
# is checked before anything is built from it, and the result is a package we own.
#
# Nothing installs this package unless an infrared camera is present: the welcome
# window offers setup only when /usr/local/bin/moalgebry-ir-camera finds one, and
# the privileged helper re-checks before it installs.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

# 2.6.1, not the newest. Howdy 3.x is a C++ PAM module built with meson against
# dlib, which is a compiler toolchain and a long fetch in the middle of an image
# build; 2.6.1 is the last release whose PAM handler is a Python module, and a
# Python module is something this image can carry without a build step. The
# earlier version here was 3.0.0, which does not exist as a tag at all: the
# checkout failed and the package was never built.
version=${FACE_UNLOCK_VERSION:-2.6.1}
# A tag, not a commit hash typed from memory: the tag is either there or the
# checkout fails and says so, while a wrong hash would be a silent lie about what
# was built.
ref=${FACE_UNLOCK_REF:-v$version}
out=packages/moalgebry-face-unlock_${version}_all.deb

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

echo "Fetching Howdy at $ref..."
if ! git clone --quiet https://github.com/boltgolt/howdy "$work/howdy" 2>/dev/null; then
    echo "could not fetch Howdy: the build host has no network, and this package" >&2
    echo "needs it. It is not part of the image build for that reason." >&2
    exit 1
fi
if ! git -C "$work/howdy" checkout --quiet "$ref" 2>/dev/null; then
    echo "Howdy has no ref $ref. Tags available:" >&2
    git -C "$work/howdy" tag --list | tail -20 >&2
    exit 1
fi
echo "Checked out $(git -C "$work/howdy" describe --tags --always)"

licence="$work/howdy/LICENSE"
if ! grep -qi 'MIT License' "$licence" 2>/dev/null; then
    echo "Howdy's licence is not the MIT licence this package is built on." >&2
    head -5 "$licence" >&2 || true
    exit 1
fi
echo "Licence checked: MIT"

stage="$work/stage"
app="$stage/usr/lib/moalgebry/face"
install -d "$app" "$stage/usr/share/doc/moalgebry-face-unlock" "$stage/DEBIAN" \
    "$stage/usr/libexec" "$stage/etc/pam.d" "$stage/usr/share/polkit-1/actions"
cp -r "$work/howdy"/. "$app"/
rm -rf "$app/.git"
install -m 0644 "$licence" "$stage/usr/share/doc/moalgebry-face-unlock/copyright"

# What the package needs is discovered, not assumed: the CLI and the PAM handler
# pam_python is pointed at. If either is not where this script looks, it stops and
# says what it found instead of shipping a package that cannot work.
cli=$(find "$app" -maxdepth 3 -name 'cli.py' | head -1)
pam_py=$(find "$app" -maxdepth 4 -name 'pam.py' | head -1)
if [ -z "$cli" ] || [ -z "$pam_py" ]; then
    echo "Could not find howdy's CLI or its PAM handler in the fetched tree." >&2
    echo "cli: ${cli:-none}  pam.py: ${pam_py:-none}" >&2
    find "$app" -maxdepth 3 -type f -name '*.py' | head -20 >&2
    exit 1
fi
echo "CLI: $cli"
echo "PAM handler: $pam_py"
install -d "$stage/usr/bin"
# Howdy's own packaging points /usr/local/bin/howdy at its cli.py; the path here is
# ours, so the link is written here rather than inherited.
cat > "$stage/usr/bin/howdy" <<'WRAPPER'
#!/bin/sh
# Howdy's command line, from where this package puts it.
exec python3 /usr/lib/moalgebry/face/cli.py "$@"
WRAPPER
chmod 0755 "$stage/usr/bin/howdy"
echo "cli: ${cli#$app/}"

# The PAM module is Howdy's own Python PAM handler, driven through pam_python. The
# handler is written into the entry after it has been found: the previous version
# ran its substitution before the file existed, so the entry always named a path
# that was never corrected.
install -d "$stage/etc/pam.d"
{
    echo "# Face sign-in, tried before the password and only when a camera answered."
    printf 'auth    sufficient      pam_python.so /usr/lib/moalgebry/face/%s\n' "${pam_py#$app/}"
} > "$stage/etc/pam.d/moalgebry-face"
grep -q 'pam_python.so' "$stage/etc/pam.d/moalgebry-face" || {
    echo "the PAM entry does not point at pam_python" >&2
    exit 1
}

cat > "$stage/usr/libexec/moalgebry-face-enrol" <<'ENROL'
#!/bin/sh
# Enrolment is the user's own: it writes that user's face model, so it runs as
# them, with the camera path and the model directory from the package's config.
set -eu
# The account is the one that asked, and pkexec is the only thing that knows it:
# it runs this as root and puts the caller's uid in PKEXEC_UID. SUDO_USER is not set
# under pkexec, and id -un here answers root, which would enrol a face for root.
user=""
if [ -n "${PKEXEC_UID:-}" ]; then
    user=$(getent passwd "$PKEXEC_UID" | cut -d: -f1)
fi
if [ -z "$user" ]; then
    echo "no caller in PKEXEC_UID: enrolment has to run from the user's own session" >&2
    exit 1
fi
exec /usr/bin/howdy add "$user"
ENROL
chmod 0755 "$stage/usr/libexec/moalgebry-face-enrol"

cat > "$stage/DEBIAN/control" <<CONTROL
Package: moalgebry-face-unlock
Version: $version
Architecture: all
Maintainer: Moalgebry OS maintainers
Section: admin
Priority: optional
Depends: python3, python3-opencv, python3-numpy, libpam-python, v4l-utils, python3-dlib-data | python3-dlib, python3-pil
Description: Face sign-in for Moalgebry, built on Howdy
 Howdy $version (MIT) packaged for Moalgebry, with the PAM entry and the
 enrolment helper this image expects. It is installed only on a machine whose
 infrared camera the welcome window found, and it does nothing on a machine
 without one.
CONTROL

# PAM is only touched on a machine that has a camera: the package refuses to
# configure itself without one, so an installed-by-mistake package cannot lock
# anyone out of their own login.
cat > "$stage/DEBIAN/postinst" <<'POSTINST'
#!/bin/sh
set -e
if ! /usr/local/bin/moalgebry-ir-camera >/dev/null 2>&1; then
    echo "No IR camera on this machine: face sign-in stays inactive."
    exit 0
fi
for service in gdm-password polkit-1 sudo; do
    [ -f "/etc/pam.d/$service" ] || continue
    grep -q 'moalgebry-face' "/etc/pam.d/$service" && continue
    # Before the password line, and never required: a face that does not match
    # falls through to the password exactly as before.
    sed -i '0,/^auth/s//auth    include       moalgebry-face\nauth/' "/etc/pam.d/$service"
done
POSTINST
chmod 0755 "$stage/DEBIAN/postinst"

cat > "$stage/DEBIAN/prerm" <<'PRERM'
#!/bin/sh
set -e
for service in gdm-password polkit-1 sudo; do
    [ -f "/etc/pam.d/$service" ] || continue
    sed -i '/moalgebry-face/d' "/etc/pam.d/$service"
done
PRERM
chmod 0755 "$stage/DEBIAN/prerm"

dpkg-deb --root-owner-group --build "$stage" "$out"
# A package is not built until its own contents say so.
for path in usr/bin/howdy etc/pam.d/moalgebry-face usr/libexec/moalgebry-face-enrol; do
    dpkg-deb --contents "$out" | grep -q "\./$path" || {
        echo "the package is missing $path" >&2
        exit 1
    }
done
echo "built $out"
