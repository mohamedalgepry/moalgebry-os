# What a person can and cannot do without a terminal

Every setting this image ships with, checked against one question: can a person
who has never opened a terminal reach it? Written as an audit, so the answer can
be argued with rather than assumed.

Status values:
- **GUI** - reachable from the desktop as shipped.
- **GUI (new)** - reachable because the welcome window we added does it.
- **Gap** - only a command line today, and it can be converted.
- **Cannot** - only a command line, and converting it would be a lie or a risk.

| Task | Where a person finds it | Status |
| --- | --- | --- |
| Language and region | Settings > Region & Language; welcome window | GUI (new) |
| Keyboard layout | Settings > Keyboard | GUI |
| Wi-Fi and network | Shell menu; Settings > Wi-Fi; welcome window opens it | GUI |
| System updates | Welcome window (apt through the polkit helper) | GUI (new) |
| Add Flathub | Welcome window (flatpak remote-add through the helper) | GUI (new) |
| Compressed swap (zram) | Welcome window (systemctl through the helper) | GUI (new) |
| Dark or light | Settings > Appearance; welcome window | GUI |
| Theme, icon set, wallpaper | Settings > Appearance; welcome window | GUI (new) |
| Fingerprint enrolment | Settings > Users (fprintd's supported front end) | GUI, needs checking with a reader |
| Users and accounts | Settings > Users | GUI |
| Printers | Settings > Printers | GUI |
| Bluetooth, sound, power, display | Settings | GUI |
| Time, date, time zone | Settings > Date & Time | GUI |
| Install a Flatpak or a snap | Needs a software centre: Ubuntu's App Center is a snap, and this image does not install it | Gap |
| Install a downloaded .deb by double-clicking | No handler is installed, so the file opens in an archive manager instead | Gap |
| Additional drivers (graphics, Wi-Fi firmware) | `software-properties-gtk` is not installed, so "Additional Drivers" does not exist | Gap |
| Disks: format, mount, check, benchmark | GNOME Disks is not installed | Gap |
| Backup and restore | No backup application is installed | Gap |
| Firewall | No firewall front end, and no firewall enabled by default | Gap |
| Secure Boot key enrolment (MOK) | `mokutil` from a terminal only | Cannot |
| SSH server, containers, development tooling | Terminal by nature; not a first-run need | Cannot |

## What "convert" means here

A gap is closed by adding the application that already exists for it, not by
writing our own settings screen for it: GNOME Disks for disks, GNOME Software or
Ubuntu's App Center for software, `software-properties-gtk` for drivers, Deja Dup
for backup, `gufw` for the firewall. Each one is a package plus, where it matters,
a desktop entry so it is findable.

The two that stay "cannot" are honest limitations rather than unfinished work.
Secure Boot key enrolment is a firmware-level operation that a desktop should not
wrap in a friendly button; and a machine that needs an SSH server or a container
runtime is being administered, not used.
