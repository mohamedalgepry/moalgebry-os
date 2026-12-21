#!/usr/bin/env bash
# Package face sign-in into our archive as moalgebry-face-unlock.
#
# The recogniser is Howdy, which is the tool Linux actually has for this: it
# enrols a face from a camera and answers PAM challenges with it. It is not in the
# Ubuntu archive, so it is fetched at a pinned tag here, its licence is checked
# before anything is built from it, and the result is a package we own.
#
# 3.0.2, not 2.6.1. Howdy 2.6.1 is the last release whose PAM handler is a Python
# module, and that module is Python 2: this image carries Python 3.14 only, so a
# 2.6.1 package installs and then cannot answer a single challenge. 3.0.2 builds a
# real PAM module (src/pam/main.cc) with meson, which needs a compiler here and
# nothing at runtime beyond its shared libraries.
#
# What this package must never do is what upstream's own postinst does: build dlib
# with pip, download the face models, and run pam-auth-update. All three happen
# here, at build time, and the PAM entry ships inactive: the welcome window's
# switch is the only thing that turns face sign-in on, and the image's default is
# a password.
#
# Nothing installs this package unless a camera is present: the welcome window
# offers setup only when /usr/local/bin/moalgebry-ir-camera finds one, and the
# privileged helper re-checks before it installs.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

version=${FACE_UNLOCK_VERSION:-3.0.2}
# A tag, not a commit hash typed from memory: the tag is either there or the
# checkout fails and says so, while a wrong hash would be a silent lie about what
# was built.
ref=${FACE_UNLOCK_REF:-v$version}
out=packages/moalgebry-face-unlock_${version}_amd64.deb
dlib_data=/usr/share/dlib-data

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

echo "Fetching Howdy at $ref..."
git clone --quiet https://github.com/boltgolt/howdy "$work/howdy"
git -C "$work/howdy" checkout --quiet "$ref"
echo "Checked out $(git -C "$work/howdy" describe --tags --always)"
source_tree="$work/howdy/howdy"

# The project line carries two versions: the project's own and the minimum meson.
# A greedy match on "version:" took the meson one and the build stopped claiming the
# tag carried ">= 0.61.0". The first version with a plain number is the project's.
built_version=$(grep -o "version: '[0-9][0-9.]*'" "$source_tree/meson.build" | head -1 | cut -d"'" -f2)
if [ "$built_version" != "$version" ]; then
    echo "the tag $ref carries version $built_version, not $version" >&2
    exit 1
fi
echo "Howdy version in the tree: $built_version"

licence="$work/howdy/LICENSE"
if ! grep -qi 'MIT License' "$licence" 2>/dev/null; then
    echo "Howdy's licence is not the MIT licence this package is built on." >&2
    head -5 "$licence" >&2 || true
    exit 1
fi
echo "Licence checked: MIT"

# The three models Howdy needs to detect, align and describe a face. Upstream's
# postinst downloads them on the installed machine; they are shipped inside this
# package instead, so installing it needs no network and no second step.
echo "Fetching the face models..."
models="$work/models"
mkdir -p "$models"
for model in dlib_face_recognition_resnet_model_v1.dat \
             mmod_human_face_detector.dat \
             shape_predictor_5_face_landmarks.dat; do
    curl --fail --silent --show-error --location --retry 3 \
        --output "$models/$model.bz2" \
        "https://github.com/davisking/dlib-models/raw/master/$model.bz2"
    bunzip2 -f "$models/$model.bz2"
    [ -s "$models/$model" ] || { echo "model $model did not arrive" >&2; exit 1; }
    echo "  $model $(stat -c%s "$models/$model") bytes"
done

# Howdy's own postinst is not used: this package is built with meson directly, so
# there is no debian/rules to run it. That is the point - upstream's postinst is
# the thing that pip-installs dlib and enables PAM.
echo "Configuring the build..."
meson setup "$work/build" "$source_tree" \
    --prefix=/usr \
    --libdir=lib/x86_64-linux-gnu \
    --buildtype=release \
    -Dconfig_dir=/etc/howdy \
    -Ddlib_data_dir="$dlib_data" \
    -Dpython_path=/usr/bin/python3 \
    -Dinstall_pam_config=false \
    -Dinstall_config=true >/dev/null
echo "Building..."
ninja -C "$work/build" >/dev/null

stage="$work/stage"
DESTDIR="$stage" ninja -C "$work/build" install >/dev/null
echo "Installed into the staging tree"

pam_module=$(find "$stage" -name 'pam_howdy.so' | head -1)
if [ -z "$pam_module" ]; then
    echo "the build produced no pam_howdy.so" >&2
    find "$stage" -name '*.so*' >&2
    exit 1
fi
echo "PAM module: ${pam_module#$stage}"

install -d "$stage$dlib_data" "$stage/etc/pam.d" "$stage/DEBIAN" \
    "$stage/usr/share/doc/moalgebry-face-unlock"
cp "$models"/*.dat "$stage$dlib_data/"
install -m 0644 "$licence" "$stage/usr/share/doc/moalgebry-face-unlock/copyright"

# The entry exists but nothing includes it: an image that shipped this active
# would be an image whose login can be opened by a photograph on a machine with a
# colour camera. The welcome window's switch adds the include, after the camera
# has been checked.
cat > "$stage/etc/pam.d/moalgebry-face" <<'PAM'
# Face sign-in. Inactive until a service includes this file, which the welcome
# window does only on a machine whose camera it found and the user switched on.
auth    sufficient      pam_howdy.so
PAM

# The shared libraries the module actually needs, read from the module rather than
# listed from memory: a missing library here is a login that fails to load PAM.
declare -A seen=()
dep_list=()
for pkg in python3 python3-opencv python3-numpy python3-dlib v4l-utils python3-pil; do
    [ -n "${seen[$pkg]:-}" ] && continue
    seen[$pkg]=1
    dep_list+=("$pkg")
done
libs=$(ldd "$pam_module" | awk '{print $3}' | grep '^/' | sort -u)
for lib in $libs; do
    pkg=$(dpkg -S "$lib" 2>/dev/null | head -1 | cut -d: -f1 || true)
    [ -n "$pkg" ] || continue
    [ -n "${seen[$pkg]:-}" ] && continue
    seen[$pkg]=1
    dep_list+=("$pkg")
done
deps=$(IFS=,; echo "${dep_list[*]}" | sed 's/,/, /g')
echo "Depends: $deps"

cat > "$stage/DEBIAN/control" <<CONTROL
Package: moalgebry-face-unlock
Version: $version
Architecture: amd64
Maintainer: Moalgebry OS maintainers
Section: admin
Priority: optional
Depends: $deps
Description: Face sign-in for Moalgebry, built on Howdy
 Howdy $version (MIT) packaged for Moalgebry, with its PAM module, the face
 models it needs and the enrolment helper this image expects. It ships inactive:
 face sign-in is switched on from the welcome window, on a machine whose camera
 that window found, and a failed or missing face falls through to the password.
CONTROL

# No pip, no downloads, no pam-auth-update: everything the package needs is inside
# it, and nothing here touches the PAM stack.
cat > "$stage/DEBIAN/postinst" <<'POSTINST'
#!/bin/sh
set -e
# The models live in the package; the directory Howdy writes its own models to is
# per user and created on enrolment.
install -d -m 0755 /etc/howdy
exit 0
POSTINST
chmod 0755 "$stage/DEBIAN/postinst"

# Removing the package must not leave a login that points at a module that is no
# longer there.
cat > "$stage/DEBIAN/prerm" <<'PRERM'
#!/bin/sh
set -e
for service in gdm-password polkit-1 sudo; do
    [ -f "/etc/pam.d/$service" ] || continue
    sed -i '/moalgebry-face/d' "/etc/pam.d/$service"
done
PRERM
chmod 0755 "$stage/DEBIAN/prerm"

# Built beside the staging tree and moved into place: a dpkg-deb that fails while
# writing leaves a truncated archive behind, and a truncated archive in packages/
# is a package the archive would publish. The disk is printed because the first
# run of this failed with a truncated archive and nothing said why.
df -h . | tail -1
dpkg-deb --root-owner-group --build "$stage" "$work/out.deb"
df -h . | tail -1
mkdir -p "$(dirname "$out")"
mv "$work/out.deb" "$out"

# A package is not built until its own contents say so.
# The listing is read once into a variable and matched with a shell pattern. A
# `dpkg-deb --contents | grep -q` pipeline looks right and is not: grep -q exits on
# the first match, dpkg-deb is killed by SIGPIPE, and with pipefail the pipeline
# reports failure for a package that does contain the file.
contents=$(dpkg-deb --contents "$out")
for path in usr/lib/x86_64-linux-gnu/security/pam_howdy.so \
            etc/pam.d/moalgebry-face \
            "$dlib_data/dlib_face_recognition_resnet_model_v1.dat" \
            "$dlib_data/shape_predictor_5_face_landmarks.dat" \
            "$dlib_data/mmod_human_face_detector.dat" \
            etc/howdy/config.ini; do
    case "$contents" in
        *"./${path#/}"*) ;;
        *)
            echo "the package is missing $path" >&2
            printf '%s\n' "$contents" >&2
            exit 1
            ;;
    esac
done
# The one thing that must NOT be in it: an active PAM entry.
case "$contents" in
*'pam-configs'*)
    echo "the package carries a pam-config, which would activate face sign-in at install" >&2
    exit 1
    ;;
esac
echo "built $out ($(stat -c%s "$out") bytes)"
