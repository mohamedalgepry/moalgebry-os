# Unshipped packages

Files here stay in the repository but are not published in the archive and are
not installed in the image.

- `moalgebry-icons-win10_*.deb`, `moalgebry-icons-win11_*.deb` reproduce
  Microsoft's icon designs and there is no licence that allows us to give them
  away. Kept for reference only.
- `moalgebry-icons-flat_1.0.1_*.deb` is not published because it cannot work
  without the Win11 set: the package is 18 KB and declares
  `Depends: moalgebry-icons-win11`, so it is an overlay on icons we may not
  distribute. Publishing it would put a package in the archive that apt refuses
  to install, and installing it would pull in the Win11 set. It can come back as
  soon as the theme side makes Flat self-contained or drops that dependency.
