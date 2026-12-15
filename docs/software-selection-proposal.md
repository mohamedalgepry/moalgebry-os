# Proposed software selection for the installer

Status: proposal. Nothing here ships until he says so. Every archive package name
was checked against the Ubuntu 26.04 indexes (main, universe, multiverse,
restricted); the Flathub entries are application IDs, not archive packages.

The mechanism is a Calamares `netinstall` step with one group per category, all
unselected by default, driven by `mods/89-calamares/package/etc/calamares/modules/netinstall.conf`.

179 items across 10 categories.

## Development and programming (38 items)
Runtimes, compilers, editors and the tools around them.

- `build-essential` — compilers, make and headers for any source build.
- `git` — version control.
- `git-lfs` — large files in git repositories.
- `gitk` — git history browser.
- `python3-pip` — install Python packages.
- `python3-venv` — isolated Python environments.
- `python3-matplotlib` — plotting in Python.
- `nodejs` — JavaScript runtime.
- `npm` — JavaScript packages.
- `golang` — Go compiler and tooling.
- `openjdk-21-jdk` — Java development kit.
- `php` — PHP runtime.
- `ruby` — Ruby runtime.
- `lua5.4` — small scripting language used by many tools.
- `rustc` — Rust compiler.
- `cargo` — Rust build tool.
- `clang` — fast C and C++ compiler.
- `llvm` — compiler toolchain libraries.
- `cmake` — build system used by most C++ projects.
- `ninja-build` — fast build backend for cmake and meson.
- `meson` — modern build system.
- `pkg-config` — find compiler and linker flags for libraries.
- `autoconf` — configure script generator.
- `automake` — Makefile generator that goes with autoconf.
- `gdb` — debugger for C, C++ and Rust.
- `valgrind` — memory error and leak detector.
- `shellcheck` — catches shell script bugs before they run.
- `universal-ctags` — tag index for code navigation.
- `doxygen` — API documentation from source comments.
- `sqlite3` — small embedded database.
- `postgresql` — full database server.
- `mariadb-server` — MySQL-compatible database server.
- `redis-tools` — client for the Redis key-value store.
- `httpie` — friendlier HTTP client for testing APIs.
- `vim` — terminal editor that is always there.
- `neovim` — modern terminal editor.
- `emacs` — editor and environment some people live in.
- `linux-tools-generic` — perf and the other kernel tracing tools.

## Office, documents and writing (8 items)
Write, calculate, present, read and typeset offline.

- `libreoffice` — the office suite, one item.
- `okular` — PDF reader with annotations.
- `calibre` — e-book library and converter.
- `foliate` — simple e-book reader.
- `xournalpp` — handwriting notes on PDFs.
- `pandoc` — convert between document formats.
- `texlive-latex-recommended` — LaTeX for maths and papers.
- `gnumeric` — lightweight spreadsheet.

## Media and creative (19 items)
Play, edit, record, photograph and publish.

- `vlc` — plays anything.
- `mpv` — minimal, fast video player.
- `gimp` — raster image editing.
- `krita` — digital painting.
- `inkscape` — vector editing.
- `blender` — 3D modelling and animation.
- `audacity` — audio recording and editing.
- `ardour` — multitrack audio production.
- `obs-studio` — screen recording and streaming.
- `kdenlive` — video editing.
- `shotcut` — simpler video editing.
- `handbrake` — video conversion and compression.
- `darktable` — photo workflow and raw development.
- `rawtherapee` — alternative raw photo processor.
- `picard` — fix music tags and identify albums.
- `easytag` — simple tag editor.
- `mkvtoolnix-gui` — remux and split video containers.
- `brasero` — burn CDs and DVDs.
- `gnome-snapshot` — take photos and videos with the webcam.

## Internet, browsers and communication (11 items)
Browsing, mail, chat, transfers and remote access.

- `thunderbird` — desktop mail client.
- `evolution` — mail, calendar and contacts in one.
- `transmission-gtk` — BitTorrent client.
- `qbittorrent` — fuller BitTorrent client.
- `deluge` — another BitTorrent client, daemon and GUI.
- `remmina` — RDP, VNC and SPICE client.
- `filezilla` — SFTP and FTP client.
- `putty` — SSH and serial client.
- `wireshark` — inspect network traffic.
- `openvpn` — VPN client.
- `wireguard-tools` — modern fast VPN.

## Learning and education (9 items)
Teaching, science, electronics and mathematics.

- `stellarium` — planetarium.
- `gcompris-qt` — educational activities for children.
- `tuxpaint` — drawing for young children.
- `kicad` — electronics design and PCB layout.
- `arduino` — microcontroller IDE.
- `fritzing` — breadboard-style electronics sketching.
- `octave` — MATLAB-compatible numerical computing.
- `r-base` — statistics and data analysis.
- `python3-notebook` — Jupyter notebooks.

## Accessibility and desktop utilities (12 items)
Reach the desktop, and keep it usable.

- `orca` — screen reader.
- `espeak-ng` — speech synthesis.
- `onboard` — on-screen keyboard.
- `dconf-editor` — inspect every GNOME setting.
- `variety` — rotating wallpapers.
- `alacarte` — edit the application menu.
- `baobab` — graphical disk usage.
- `keepassxc` — password manager.
- `gsmartcontrol` — disk health in a window.
- `gdebi` — install a single .deb with dependencies.
- `gnome-tweaks` — GNOME settings the panel hides.
- `localepurge` — drop unused locales after install.

## Virtualisation and containers (10 items)
Run other systems and other software safely.

- `virtualbox` — run other systems in a window.
- `gnome-boxes` — simple virtual machines.
- `virt-manager` — manage libvirt machines.
- `virtinst` — command line for creating machines.
- `qemu-system-x86` — the emulator underneath all of it.
- `libvirt-daemon-system` — the service virt-manager talks to.
- `podman` — rootless containers.
- `buildah` — build container images.
- `skopeo` — copy images between registries.
- `distrobox` — run another distribution's tools in a container.

## System tools (2 items)
Maintenance, partitions and recovery.

- `timeshift` — system snapshots and rollback.
- `gparted` — partition editor with a GUI.

## Command line only (60 items)
Terminal tools that the graphical store does not carry.

- `tmux` — persistent terminal sessions.
- `screen` — the older alternative to tmux.
- `htop` — process viewer.
- `btop` — prettier process and resource monitor.
- `glances` — everything about the machine in one view.
- `nvtop` — GPU monitoring.
- `ncdu` — disk usage browser.
- `duf` — df with a readable table.
- `ripgrep` — fast recursive search.
- `fd-find` — friendlier find.
- `bat` — cat with syntax highlighting.
- `fzf` — fuzzy finder for anything.
- `jq` — JSON on the command line.
- `yq` — YAML on the command line.
- `tree` — directory trees.
- `rsync` — incremental copy and backup.
- `unzip` — ZIP archives.
- `zip` — create ZIP archives.
- `7zip` — modern archive tool, replaces p7zip-full on 26.04.
- `aria2` — fast multi-connection downloader.
- `curl` — HTTP client.
- `wget` — downloader for scripts and mirrors.
- `w3m` — browse the web in a terminal.
- `lynx` — the other terminal browser.
- `mc` — two-pane file manager.
- `zsh` — shell with better completion.
- `fish` — shell with friendly defaults.
- `bind9-dnsutils` — dig, nslookup and host.
- `whois` — domain registration lookup.
- `net-tools` — ifconfig and route for old scripts.
- `traceroute` — where packets stop.
- `mtr-tiny` — traceroute that keeps updating.
- `iperf3` — network throughput testing.
- `nmap` — port and host scanning.
- `tcpdump` — packet capture.
- `iftop` — live bandwidth per connection.
- `nethogs` — live bandwidth per process.
- `socat` — plumbing between sockets and files.
- `lsof` — which process holds that file or port.
- `iotop` — per-process disk I/O.
- `sysstat` — sar and iostat history.
- `smartmontools` — disk health.
- `nvme-cli` — NVMe drive management.
- `lm-sensors` — temperatures and fans.
- `powertop` — power and battery diagnostics.
- `apt-file` — which package ships that file.
- `ghostscript` — PostScript and PDF processing.
- `poppler-utils` — pdftotext and friends.
- `libimage-exiftool-perl` — read and write image metadata.
- `sox` — audio conversion and effects.
- `ffmpeg` — the media toolkit everything else uses.
- `yt-dlp` — download video and audio.
- `mysql-client` — talk to MySQL and MariaDB.
- `postgresql-client` — talk to PostgreSQL.
- `speedtest-cli` — measure the connection.
- `hyperfine` — benchmark a command.
- `entr` — re-run a command when files change.
- `ranger` — terminal file manager.
- `nnn` — fast terminal file manager.
- `taskwarrior` — task management in the terminal.

## Applications from Flathub (10 items)
Sandboxed applications installed from Flathub.

- `com.usebottles.bottles` — Flatpak from Flathub.
- `com.github.tchx84.Flatseal` — Flatpak from Flathub.
- `org.telegram.desktop` — Flatpak from Flathub.
- `io.element.Element` — Flatpak from Flathub.
- `md.obsidian.Obsidian` — Flatpak from Flathub.
- `com.bitwarden.desktop` — Flatpak from Flathub.
- `com.spotify.Client` — Flatpak from Flathub.
- `com.discordapp.Discord` — Flatpak from Flathub.
- `net.ankiweb.Anki` — Flatpak from Flathub.
- `org.freecad.FreeCAD` — Flatpak from Flathub.


## Our apt repository

One repository, as decided: this one. `packages/` holds our .debs and
`ci/build-repo.sh` generates the index under `repo/`, whose `Filename` entries
point back at `packages/` so nothing is stored twice. The image installs from
that repository with MOALGEBRY_REPO_URL pointing at wherever the tree is served;
Ubuntu keeps the base and security, and the pin in `mods/88-moalgebry-repo` makes
sure only names we own can come from us.

Signing is settled: the archive has one dedicated key, passphrase protected,
whose private half exists only as the repository's CI secrets
(`APT_SIGNING_KEY`, `APT_SIGNING_KEY_PASSPHRASE`) and never in git or in the
image. The public key is committed twice: `archive/moalgebry-archive-keyring.gpg`
is the keyring the image ships at /usr/share/keyrings/moalgebry-archive-keyring.gpg,
and `archive/public.asc` is the same key in text form for anyone to compare.
`ci/build-repo.sh` signs Release into Release.gpg and InRelease and then verifies
InRelease against the committed keyring, so a build with a broken key fails
instead of publishing an index nothing can check.

The image trusts it with `signed-by=`, never `trusted=yes`, so this key can only
vouch for this archive. The source line is:

    deb [signed-by=/usr/share/keyrings/moalgebry-archive-keyring.gpg] https://raw.githubusercontent.com/mohamedalgepry/moalgebry-os/repo stable main

`ci/publish-repo.sh` publishes the index and the packages to the `repo` branch of
this repository, which is what raw.githubusercontent.com serves.

Key: `Moalgebry Archive (package signing) <archive@moalgebry.invalid>`,
id `E6638D9F5EC19137`,
fingerprint `54D2AD70A08E949F5BFEA141E6638D9F5EC19137`.

Losing the private key means no further updates for anyone who installed from
this archive; they would have to re-add a new key by hand. That is why the key id
and fingerprint are written down here.
