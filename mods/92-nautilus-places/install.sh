#!/bin/bash
set -e
set -o pipefail
set -u

# A file manager that shows the disks. Nautilus has no devices section, so the
# mounted volumes are turned into GTK bookmarks: that is what puts a drive, a
# partition or a USB stick in the sidebar with its label on it. The bookmarks are
# rebuilt at login and whenever a device is mounted or removed, because a stale
# bookmark to a partition that is gone is worse than none.

print_ok "Installing the places writer..."
install -d -m 0755 /usr/local/bin
cat > /usr/local/bin/moalgebry-places <<'PY'
#!/usr/bin/env python3
"""Write the sidebar places from what is actually mounted.

Nautilus reads ~/.config/gtk-3.0/bookmarks and gtk-4.0/bookmarks, one
"URI label" per line. Volumes appear with their filesystem label, or with the
mount point's name when the filesystem has no label, which is what makes a USB
stick show up as "KINGSTON" rather than "1A2B-3C4D".
"""
import os
import subprocess
import sys
import urllib.parse

HOME = os.path.expanduser("~")
PLACES = [
    "file://{home} Home".format(home=HOME),
]

# Mount points a person thinks of as "a disk", not as part of the system.
ROOTS = ("/media/", "/mnt/", "/run/media/", "/Volumes/")
# Filesystems that are never interesting in a file manager sidebar.
SKIP_FS = {
    "squashfs", "iso9660", "overlay", "tmpfs", "devtmpfs", "proc", "sysfs",
    "cgroup", "cgroup2", "ramfs", "autofs", "efivarfs", "tracefs", "debugfs",
    "securityfs", "pstore", "bpf", "configfs", "fusectl", "hugetlbfs",
    "mqueue", "nsfs", "binfmt_misc",
}


def mounts():
    """(mountpoint, device, fstype) for everything currently mounted."""
    try:
        with open("/proc/mounts", encoding="utf-8") as handle:
            for line in handle:
                parts = line.split()
                if len(parts) < 3:
                    continue
                device, mountpoint, fstype = parts[0], parts[1], parts[2]
                mountpoint = mountpoint.replace("\\040", " ")
                yield mountpoint, device, fstype
    except OSError:
        return


def label_for(device, mountpoint):
    if device.startswith("/dev/"):
        try:
            out = subprocess.run(
                ["lsblk", "-no", "LABEL", device],
                capture_output=True, text=True, timeout=5)
            label = out.stdout.strip().splitlines()
            if label and label[0].strip():
                return label[0].strip()
        except (OSError, subprocess.SubprocessError):
            pass
    return os.path.basename(mountpoint.rstrip("/")) or mountpoint


def build():
    places = list(PLACES)
    seen = {HOME}
    for mountpoint, device, fstype in mounts():
        if fstype in SKIP_FS or not device.startswith("/dev/"):
            continue
        if not mountpoint.startswith(ROOTS):
            continue
        if mountpoint in seen:
            continue
        seen.add(mountpoint)
        uri = "file://" + urllib.parse.quote(mountpoint)
        places.append("{uri} {label}".format(uri=uri, label=label_for(device, mountpoint)))
    return places


def write():
    places = build()
    for version in ("gtk-3.0", "gtk-4.0"):
        directory = os.path.join(os.environ.get("XDG_CONFIG_HOME", os.path.join(HOME, ".config")), version)
        os.makedirs(directory, exist_ok=True)
        target = os.path.join(directory, "bookmarks")
        temporary = target + ".new"
        with open(temporary, "w", encoding="utf-8") as handle:
            handle.write("\n".join(places) + "\n")
        os.replace(temporary, target)


if __name__ == "__main__":
    if "--watch" in sys.argv:
        # Rewrite on every device event. lsblk --poll prints one line per change
        # and never exits, so this loop ends when the session does.
        write()
        try:
            process = subprocess.Popen(
                ["lsblk", "--poll", "--noheadings", "--output", "NAME"],
                stdout=subprocess.PIPE, text=True)
            for _ in process.stdout:
                write()
        except (OSError, KeyboardInterrupt):
            pass
    else:
        write()
PY
chmod 0755 /usr/local/bin/moalgebry-places
judge "Install the places writer"

print_ok "Wiring it to login and to device events..."
install -d -m 0755 /etc/xdg/autostart
cat > /etc/xdg/autostart/moalgebry-places.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=Moalgebry places
Comment=Show mounted drives and partitions in the file manager sidebar
Exec=/usr/local/bin/moalgebry-places --watch
X-GNOME-Autostart-enabled=true
NoDisplay=true
EOF
judge "Wire the places writer"

print_ok "Setting the file manager's defaults..."
# The dconf database is written by mod 91, which owns the desktop defaults; this
# only adds the file manager keys to it, so there is one place that holds them.
cat >> /etc/dconf/db/local.d/10-moalgebry-theme <<'EOF'

[org/gnome/nautilus/preferences]
# A details list, folders before files, sorted by name: what the file manager he
# liked does, and what a person expects when they open a folder of documents.
default-folder-viewer='list-view'
sort-directories-first=true
default-sort-order='name'
show-create-link=false
show-delete-permanently=false

[org/gnome/nautilus/list-view]
default-visible-columns=['name', 'size', 'type', 'date_modified']
default-column-order=['name', 'size', 'type', 'date_modified']
use-tree-view=false
EOF
if command -v dconf >/dev/null 2>&1; then
    dconf update || true
fi
judge "Set the file manager defaults"

print_ok "Styling the file manager..."
# GTK4 reads this for every application; the selectors are narrow on purpose so
# only the file manager is affected and nothing else in the desktop moves.
install -d -m 0755 /etc/gtk-4.0
cat > /etc/gtk-4.0/gtk.css <<'EOF'
/* Moalgebry: the file manager, closer to the one he liked.
 *
 * Prototype. Narrow selectors, so this changes Nautilus and nothing else.
 */

/* Roomier rows: the default list is tight enough that a folder of files reads
 * as a wall. */
.nautilus-list-view row {
    min-height: 42px;
    padding-top: 4px;
    padding-bottom: 4px;
}

/* Rounded content area, so the list does not butt into the window edge. */
.nautilus-window .sidebar {
    border-radius: 0;
}

.nautilus-window scrolledwindow {
    border-radius: 10px;
}

/* The selection uses the theme accent; this makes it a filled rounded pill
 * instead of the default rectangle, which is the shape he pointed at. */
.nautilus-list-view row:selected {
    border-radius: 8px;
}

/* Drives in the sidebar get the same room as the places above them. */
.nautilus-window .sidebar row {
    min-height: 34px;
}
EOF
judge "Style the file manager"
