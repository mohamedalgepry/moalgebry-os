#!/usr/bin/env bash
# Package dlib's Python bindings into our archive.
#
# Howdy needs dlib from Python, and Ubuntu packages dlib for C++ only: libdlib20.0,
# libdlib-dev and libdlib-data are there, and there is no python3-dlib in any suite.
# Without the bindings Howdy's enrolment cannot run, so face sign-in cannot work,
# so this builds them once and publishes the result like any other package.
#
# It has to be built on the same Python the image runs, which is why the workflow
# that calls this uses the 26.04 runner: a wheel built against another Python minor
# version would install and then fail to import on the machine that needs it.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

version=${DLIB_VERSION:-20.0.1}
out=packages/python3-dlib_${version}_amd64.deb

python=$(command -v python3)
pyver=$("$python" -c 'import sys; print("%d.%d" % sys.version_info[:2])')
echo "building dlib $version for Python $pyver with $python"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# The bindings are compiled here, not fetched as a wheel: dlib publishes source
# only, and a compiled extension has to match this interpreter exactly.
"$python" -m pip install --no-cache-dir --break-system-packages \
    --target "$work/site" "dlib==$version"

stage="$work/stage"
mkdir -p "$stage/DEBIAN" \
         "$stage/usr/lib/python3/dist-packages" \
         "$stage/usr/share/doc/python3-dlib"
# Everything pip produced, not just the dlib/ directory: the compiled extension is
# a top-level module beside it (_dlib_pybind11...so), and copying only the package
# directory produced a package whose own import check failed with
# "No module named '_dlib_pybind11'".
cp -r "$work/site"/. "$stage/usr/lib/python3/dist-packages/"
rm -rf "$stage/usr/lib/python3/dist-packages"/bin
find "$stage/usr/lib/python3/dist-packages" -name '__pycache__' -prune -exec rm -rf {} +
ls -1 "$stage/usr/lib/python3/dist-packages" | sed 's/^/  packaged: /' 
# The licence ships with the package, as it does for every other package here.
if [ -f "$work/site/dlib-${version}.dist-info/LICENSE.txt" ]; then
    cp "$work/site/dlib-${version}.dist-info/LICENSE.txt" "$stage/usr/share/doc/python3-dlib/copyright"
elif [ -f "$work/site/dlib-${version}.dist-info/licenses/LICENSE.txt" ]; then
    cp "$work/site/dlib-${version}.dist-info/licenses/LICENSE.txt" "$stage/usr/share/doc/python3-dlib/copyright"
fi

cat > "$stage/DEBIAN/control" <<CONTROL
Package: python3-dlib
Version: $version
Architecture: amd64
Maintainer: Moalgebry OS maintainers
Section: python
Priority: optional
Depends: python3 (>= $pyver), libc6, libstdc++6, libopenblas0 | libatlas3-base, libgomp1
Description: dlib machine learning toolkit, Python bindings
 dlib $version built as Python bindings for Python $pyver. Ubuntu packages dlib
 for C++ only; Howdy needs it from Python, and this is that piece.
CONTROL

dpkg-deb --root-owner-group --build "$stage" "$out"

# A package is not built until it says so: the module has to import on this
# interpreter, from the files that were packaged, not from the build directory.
PYTHONPATH="$stage/usr/lib/python3/dist-packages" "$python" - <<'CHECK'
import dlib
print("dlib imports:", dlib.__version__)
CHECK
echo "built $out"
