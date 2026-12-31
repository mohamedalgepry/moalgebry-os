<a name="moalgebry-os"></a>
# Moalgebry OS

**Moalgebry OS** is a desktop Linux distribution built on Ubuntu 26.04 (resolute), with its own
look, its own installer and its own first-boot welcome window. This repository is the whole
build: the image pipeline, every package we ship, the installer configuration and the CI that
installs the image onto a disk and boots it.

The base is Ubuntu, not a re-badged copy of somebody else's distribution: `os-release` keeps
`ID=ubuntu`, apt points at the four Ubuntu suites signed by `ubuntu-archive-keyring`, and no
third-party distribution package enters the image. The build scripts descend from the AnduinOS 2
build system, which is credited in [OSS.md](./OSS.md) along with every other project we ship.

## What is in the image

- **Ubuntu 26.04 base** from the official archive, with `snapd` and `flatpak` available.
- **Our look**: the Moalgebry GTK and Shell themes, the Clear icon set with Fluent underneath as
  the fallback, our wallpapers and fonts, and a bottom panel with Start carrying our emblem in the
  centred group beside the running apps, the clock and status at the right, and the power entries
  inside the Start menu.
- **Our installer**: Calamares with our branding, our partitioning layout and our own checks. It
  refuses to call an install finished if the target disk cannot start.
- **Our welcome window**: a GTK4/libadwaita app that reaches every first-boot step through a
  supported backend, with no terminal required for any of it.
- **No vendor packages**: the pipeline fails if an `anduinos-*` package appears in the manifest.

## Repository layout

| Path | What it is |
| --- | --- |
| `build.sh` | The build orchestrator: base system, chroot, payload export, ISO assembly. |
| `args.sh` | Every build setting: base version, names, archive URL, identity, build switches. |
| `mods/` | Ordered build stages, each a directory with `install.sh` that runs inside the chroot. |
| `packages/` | Our own Debian packages, built and installed from here. |
| `ci/` | The workflows' harnesses: image build, install-to-disk, desktop checks, screenshots. |
| `tests/` | Unit tests for the harness and the build's own contracts. |
| `unshipped/` | Packages we keep but do not ship. |

## A frame is the only evidence

Every check in the harnesses that decides "it appeared" or "it is not there" reads that from
the screen: a window is this program when its strip carries the seven tabs, a page is named
after what it draws, the panel is measured in pixels. A process count, a counter, or a
picture that merely changed says nothing on its own, and both mistakes cost a run: on 30
December a window was reported missing while it was on screen, and on 31 December a window
that was already open was timed as if it had just appeared.

## Rust changes are built before they are pushed

The sandbox this repository is worked in cannot compile the settings app: it has no GTK
4.16 development files and no root to install them, so `cargo check` stops at
`No package 'glib-2.0' found`. Two things are done instead, and both are cheap:

- the exact construct is compiled on its own with `rustc` (a `static OnceLock`, an
  `env::var` check, a formatted `eprintln!`), which is what catches a name or a type that
  does not exist;
- `rustfmt --check` parses the whole file, which is what catches a syntax error.

Neither replaces a real build, so **no Rust change is pushed before the `Settings shot`
workflow has built it**: it runs `cargo build --release` and photographs the window in
about ten minutes, and it publishes nothing. A change that reaches `ubuntu-base` without
that gate has already cost a run: on 31 December a missing `started` in scope failed the
build twenty minutes into an install run.

## Building

The build runs on a disposable Ubuntu 26.04 machine or runner and needs root for `debootstrap`,
`chroot` and loop mounts:

```bash
git clone https://github.com/mohamedalgepry/moalgebry-os.git
cd moalgebry-os
make                      # build dist/Moalgebry-<version>-amd64.iso
make menuconfig           # edit args.sh through a text UI
```

The GitHub workflows do the same thing on a throwaway runner: build the image, boot it, install it
onto a disposable disk, boot that disk, and photograph the result. Nothing is built on, or written
to, a machine anybody uses.

`args.sh` holds the settings; an environment value always wins over the file, so the workflows
configure a build without editing the tree.

## Licence

Our own code and packages are GPL-3.0-or-later. The image contains software under many licences;
[OSS.md](./OSS.md) records what we ship, under which licence, where it came from and how to obtain
its source. Attribution to the projects this work is built on is kept there, not removed.

## Status

A work in progress. The desktop, the installer and the welcome window exist and are photographed in
CI; the install-to-disk path is being fixed and is not yet proven end to end.
