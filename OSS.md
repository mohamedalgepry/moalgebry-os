# Third-party software and notices

This document says what Moalgebry OS ships that we did not write, where it comes from, under which
licence, and where its source is. It also records what this work is built on. Nothing here is
removed for appearance: the obligations of the licences below are the reason the sections exist.

## 1. The base system

The image is assembled from the **Ubuntu 26.04 (resolute)** archive, from `archive.ubuntu.com`,
with the four suites signed by `ubuntu-archive-keyring`. Those packages keep their own copyright
and licence files, installed in `/usr/share/doc/<package>/copyright`, and the common licence texts
are in `/usr/share/common-licenses/`. The full package inventory of any image is generated with it,
as `LiveOS/filesystem.manifest` on the ISO.

## 2. The build system this repository descends from

The build pipeline in this repository began as the **AnduinOS 2** build system
(<https://github.com/AiursoftWeb/AnduinOS-2>), Copyright (C) 2026 AnduinOS / AnduinXue, licensed
under **GPL-3.0-or-later**. `build.sh`, `args.sh`, `makefile`, `menuconfig.sh`, `mods/` and parts of
`ci/` are derived from it and have been changed extensively here: the base is plain Ubuntu, the
installer, the theme packages, the welcome window, the archive and the CI harnesses are ours.

Our changes to those files are GPL-3.0-or-later as well, and the corresponding source is this
repository. Keeping the upstream notice is a condition of the licence, not a courtesy.

## 3. GNOME Shell extensions

| Component | Source | Licence |
| --- | --- | --- |
| **ArcMenu** (`arcmenu@arcmenu.com`) | <https://gitlab.com/arcmenu/ArcMenu> | GPL-2.0 |
| **Dash to Panel** (`dash-to-panel@jderose9.github.com`) | <https://github.com/home-sweet-gnome/dash-to-panel> | GPL-2.0 |
| **User Themes** (`user-theme@gnome-shell-extensions.gcampax.github.com`) | GNOME Shell extensions, from the Ubuntu archive | GPL-2.0-or-later |
| **DING** (desktop icons), where installed | Ubuntu archive | GPL-2.0-or-later |

ArcMenu and Dash to Panel source is vendored in `mods/91-theme/arcmenu` and
`mods/91-theme/dash-to-panel`, each with its `COPYING`, and is packaged as
`gnome-shell-extension-arcmenu` and `gnome-shell-extension-dashtopanel` for this distribution. The
panel extension we write ourselves (`moalgebry-panel@moalgebry`) is ours, GPL-3.0-or-later.

## 4. Icons, themes and artwork

| Package | What it is | Licence and credit |
| --- | --- | --- |
| `moalgebry-icons-clear` | The shipped icon set: our own drawing on top of the Fluent icon grid. | GPL-3.0-or-later. Derived from the **Fluent icon theme** by vinceliuice (<https://github.com/vinceliuice/Fluent-icon-theme>), GPL-3.0. |
| `moalgebry-icons-flat` | The second icon set, installed so it can be picked without a download. | GPL-3.0-or-later, same derivation. |
| `moalgebry-icons-fluent` | The Fluent icon theme itself, kept as the fallback underneath Clear. | GPL-3.0, vinceliuice. |
| `moalgebry-gtk-theme` | The Moalgebry GTK theme, written for this distribution. | GPL-3.0-or-later, ours. |
| `moalgebry-shell-theme` | The GNOME Shell theme, ours. | GPL-3.0-or-later, ours. |
| `moalgebry-wallpapers` | Our wallpapers and the emblem artwork. | Ours. |
| `moalgebry-fonts` | Fonts we ship; each font keeps its own licence. | See `/usr/share/doc/moalgebry-fonts/copyright`. |

Icon themes are derivative works of the Fluent icon theme and stay under GPL-3.0; the artwork we
drew (the emblem, the wallpapers, the Clear set's additions) is ours and carries the same licence
because it is distributed as part of those sets.

**Not shipped:** two icon sets that reproduce Microsoft's Windows 10 and Windows 11 designs are
kept in `unshipped/` and are not installed by any build. The Windows-shaped *layouts* the welcome
window offers are our own drawing and our own layout; no Microsoft artwork is used.

## 5. Installer and first-boot applications

| Component | Source | Licence |
| --- | --- | --- |
| **Calamares** | Ubuntu archive; <https://calamares.io> | GPL-3.0-or-later |
| **Calamares branding, modules and checks** in `mods/89-calamares` | ours | GPL-3.0-or-later |
| **Moalgebry Welcome** (`mods/93-welcome`) | ours, GTK4 / libadwaita | GPL-3.0-or-later |
| **libadwaita, GTK 4** | Ubuntu archive | LGPL-2.1-or-later |

The welcome window's face-sign-in helper uses **Howdy** (<https://github.com/boltgolt/howdy>,
MIT) only when an infrared camera is present, and the package is built by
`ci/build-face-unlock-package.sh`; it is not installed on machines without one.

## 6. Live image components

- **dracut** (Ubuntu archive, GPL-2.0-or-later) builds the Live initrd.
- **squashfs-tools**, **rsync**, **xorriso**, **mtools**, **GRUB** and **syslinux/isolinux** come
  from the Ubuntu archive under their own licences and are used to assemble the ISO.
- The GRUB theme, when one is installed, is our own artwork; until it exists the Live menu uses
  GRUB's defaults and the build says so.

## 7. Our own packages

`moalgebry-desktop-defaults`, `moalgebry-login-defaults`, `moalgebry-gtk-theme`,
`moalgebry-shell-theme`, `moalgebry-icons-clear`, `moalgebry-icons-flat`, `moalgebry-icons-fluent`,
`moalgebry-wallpapers`, `moalgebry-fonts`, `gnome-shell-extension-arcmenu`,
`gnome-shell-extension-dashtopanel`. Their sources are in this repository, under `packages/` and
`mods/`; the first four are ours, and the two extension packages repackage the upstream projects
named in section 3.

## 8. Obtaining the corresponding source

- Our code and our packaging: this repository, <https://github.com/mohamedalgepry/moalgebry-os>.
- The build system we descend from: <https://github.com/AiursoftWeb/AnduinOS-2>.
- Everything from Ubuntu: the archive, with `apt-get source <package>` on a machine with `deb-src`
  lines enabled, or from <https://launchpad.net/ubuntu>.
- ArcMenu and Dash to Panel: the repositories in section 3, at the versions recorded in
  `mods/91-theme/*/metadata.json`.
- The Fluent icon theme: the repository in section 4.

If any of this is incomplete for a licence you rely on, say so in an issue on this repository and
it will be fixed rather than argued about.
