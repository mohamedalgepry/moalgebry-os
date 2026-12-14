# Proposed software selection for the installer

Status: proposal for the owner to add to and cut. Nothing here ships until he
says so. The mechanism (a Calamares `netinstall` step with one group per
category) is already wired; changing the list is editing this file's counterpart
in `mods/89-calamares/package/etc/calamares/modules/netinstall.conf`.

Every package name below was checked against the Ubuntu 26.04 archive indexes
(main and universe). The Flathub entries are application IDs, not archive
packages, and are installed from Flathub.

## Development
- build-essential — compilers, make and headers, needed by almost any source build.
- git — version control.
- python3-pip — install Python packages.
- python3-venv — isolated Python environments instead of system-wide installs.
- nodejs — JavaScript runtime.
- npm — the JavaScript package manager.
- rustc — Rust compiler.
- cargo — Rust build tool and package manager.
- vim — terminal editor that is always there.
- neovim — modern terminal editor.
- gdb — debugger for C, C++ and Rust.
- shellcheck — catches shell script bugs before they run.
- docker.io — containers, as a service.

## Office and documents
- libreoffice-writer — word processing.
- libreoffice-calc — spreadsheets.
- libreoffice-impress — presentations.
- thunderbird — desktop mail client.

## Media
- vlc — plays anything.
- gimp — raster image editing.
- inkscape — vector editing.
- audacity — audio recording and editing.
- obs-studio — screen recording and streaming.
- ffmpeg — the command-line media toolkit everything else uses.

## Internet and remote access
- transmission-gtk — BitTorrent client.
- remmina — RDP, VNC and SPICE client.
- filezilla — SFTP and FTP client.

## System tools
- timeshift — system snapshots and rollback.
- gparted — partition editor with a GUI.
- gnome-tweaks — settings GNOME keeps out of the main panel.
- localepurge — drops unused locales after install, saves space.

## Command line only (all CLI, no graphical interface)
- tmux — persistent terminal sessions.
- screen — the older alternative to tmux.
- htop — process viewer.
- ncdu — disk usage browser.
- ripgrep — fast recursive search.
- fd-find — friendlier find.
- bat — cat with syntax highlighting.
- jq — JSON on the command line.
- tree — directory trees.
- rsync — incremental copy and backup.
- unzip — ZIP archives.
- zip — create ZIP archives.
- 7zip — modern archive tool, replaces p7zip-full on 26.04.
- curl — HTTP client.
- wget — downloader for scripts and mirrors.
- bind9-dnsutils — dig, nslookup and host.
- net-tools — ifconfig and route, for old habits and old scripts.
- traceroute — where packets stop.
- iperf3 — network throughput testing.
- nmap — port and host scanning.
- tcpdump — packet capture.
- socat — plumbing between sockets and files.
- lsof — which process holds that file or port.
- iotop — per-process disk I/O.
- sysstat — sar and iostat history.
- smartmontools — disk health.
- nvme-cli — NVMe drive management.
- lm-sensors — temperature and fan readings.
- powertop — power and battery diagnostics.
- apt-file — which package ships that file.

## Applications from Flathub
- com.usebottles.bottles — Bottles, run Windows applications.
- com.github.tchx84.Flatseal — manage Flatpak permissions.
- org.telegram.desktop — Telegram desktop.
- md.obsidian.Obsidian — Obsidian notes.
- com.bitwarden.desktop — Bitwarden password manager.
- com.spotify.Client — Spotify.
- com.discordapp.Discord — Discord.

## Open questions for him
- Whether the Flathub entries should be on by default for the Flathub remote to
  be added at all, or whether the remote is added always and only apps are optional.
- Whether LibreOffice should be one item or three, since most people want the
  whole suite.
- Whether docker.io belongs in a desktop selection at all, given it enables a
  service on first boot.
