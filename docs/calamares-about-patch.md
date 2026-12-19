# Moalgebry's installer About dialog

Upstream Calamares 3.3.14 uses a fixed Calamares name and icon for its About
window. The patch in `packages/src/moalgebry-calamares/about-branding.patch`
uses `productName` and `productIcon` from the installed branding descriptor
instead. The original version and copyright/author links remain in the body.

`ci/build-moalgebry-calamares.sh` obtains the exact Ubuntu source and packaging
revision from the signed Resolute APT source indexes, applies the patch after
Ubuntu's patches, builds with Ubuntu's CMake configuration, and wraps only the
resulting executable in `moalgebry-calamares`. Regular vendor libraries and
plugins still come from Ubuntu. The package requires the matching Calamares
version. On an Ubuntu revision update, refresh the pin and rebuild, then test
opening About and walking a real installation before updating the shipped deb.
The build uses an amd64-only Ubuntu root and verifies that the ELF has no
x86-64-v2/v3/v4 requirement before it is packaged. The tested amd64 image uses the Moalgebry executable via its own menu entry;
the Ubuntu package's files are neither diverted nor overwritten.
