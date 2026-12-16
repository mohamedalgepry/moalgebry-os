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

version=${FACE_UNLOCK_VERSION:-3.0.0}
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

# What the package needs is discovered, not assumed: the CLI howdy installs and
# the PAM handler it hands to pam_python. If either is not where this script looks,
# it stops and says what it found instead of shipping a package that cannot work.
cli=$(find "$app" -maxdepth 3 -name howdy -type f -perm -u+x | head -1)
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
ln -sf "/usr/lib/moalgebry/face/${cli#$app/}" "$stage/usr/bin/howdy"
sed -i "s#/usr/lib/moalgebry/face/pam.py#/usr/lib/moalgebry/face/${pam_py#$app/}#" \
    "$stage/etc/pam.d/moalgebry-face"

# The PAM module is Howdy's own Python PAM handler, driven through pam_python.
cat > "$stage/etc/pam.d/moalgebry-face" <<'PAM'
# Face sign-in, tried before the password and only when a camera answered.
auth    sufficient      pam_python.so /usr/lib/moalgebry/face/pam.py
PAM

cat > "$stage/usr/libexec/moalgebry-face-enrol" <<'ENROL'
#!/bin/sh
# Enrolment is the user's own: it writes that user's face model, so it runs as
# them, with the camera path and the model directory from the package's config.
set -eu
user="${SUDO_USER:-$(id -un)}"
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
Depends: python3, python3-opencv, python3-numpy, libpam-python, v4l-utils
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
