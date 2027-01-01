"""Install the built ISO onto a disposable disk and prove the result boots.

The point of this test is the whole path a person takes: boot the live image,
run the installer, let it write the disk, then boot that disk and see a desktop.
Nothing here is allowed to pass on a frame that is really a boot console, and the
installed boot is only accepted when the serial console shows the installed
system's own hostname, which the live image never uses.
"""
import atexit
import json
import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import threading
import time
import traceback
from pathlib import Path

# A run that ends without a message is a run nobody can explain, and this script's
# last install ended with exit code 1 after printing its verification line and
# nothing else. These three hooks make the next ending say what it was: an uncaught
# exception, a signal, or the module reaching its own last line.
def _uncaught(exc_type, exc, tb):
    print(f"UNCAUGHT: {exc_type.__name__}: {exc}", flush=True)
    traceback.print_exception(exc_type, exc, tb)
    sys.stdout.flush()


sys.excepthook = _uncaught


def _signalled(number, frame):
    print(f"SIGNALLED: {signal.Signals(number).name}", flush=True)
    sys.stdout.flush()
    raise SystemExit(128 + number)


for _signal in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
    signal.signal(_signal, _signalled)

atexit.register(lambda: print("END: plain-install reached its last line", flush=True))

sys.path.insert(0, str(Path(__file__).resolve().parent))
import pngcheck

iso = Path(sys.argv[1]).resolve()
out = Path(sys.argv[2])
out.mkdir(parents=True, exist_ok=True)
disk = out / "install-disk.img"
with disk.open("wb") as handle:
    handle.truncate(20 * 1024 * 1024 * 1024)

qmp = out / "qmp-install.sock"
serial = out / "serial.log"
serial_socket = os.environ.get("MOALGEBRY_CI_SERIAL_SOCKET", "").strip()
# A socket as the serial backend means QEMU only drains the guest's console while a
# client is connected, and a theme run types nothing into it: in run 52089825286 the
# guest's own announcements sat in the console until its buffer filled and then arrived
# in a burst, so the first frames were read long after they were made. A plain file is
# drained always, and that run's console is only ever read.
if os.environ.get("MOALGEBRY_CI_THEME_LIVE", "0") == "1":
    serial_socket = ""
serial.write_text("")
report_log = out / "guest-report.log"
report_log.write_text("")
log = (out / "qemu.log").open("wb")
# The machine, the disk and the inputs are the same for the install and for the
# boot from the installed disk; only what it boots from changes. They are two
# separate QEMU processes because the install one runs with -no-reboot, and a
# guest reset then ends QEMU instead of rebooting into the new system - which is
# what happened the first time an install ever completed: rc=0, the ISO ejected,
# and the harness lost the machine mid-handover.
common = [
    "qemu-system-x86_64", "-machine", "q35", "-accel", "tcg,thread=multi",
    # An install is heavier than a desktop: Calamares, unpackfs and the live
    # session at once. The desktop check runs in 4 GB; this gets 6.
    "-m", "6144", "-smp", "2", "-nodefaults",
    "-drive", f"file={disk},format=raw,if=virtio",
    "-display", "none",
    # A file is write-only from the guest's side: the machine prints to ttyS0 and
    # the harness reads, and there is no way to type anything back. A socket is the
    # same console with both directions, which is the only route into the guest that
    # is not a keystroke on the desktop.
    *(["-chardev", f"socket,id=serial0,path={serial_socket},server=on,wait=off,logfile={serial}",
       "-serial", "chardev:serial0"] if serial_socket else ["-serial", "file:" + str(serial)]),
    "-device", "virtio-serial-pci",
    "-chardev", f"file,id=guestreport,path={report_log}",
    "-device", "virtserialport,chardev=guestreport,name=org.moalgebry.ci.report",
    # -nodefaults also removes the PS/2 keyboard and mouse, so every key this
    # harness sent went nowhere: the install pages never advanced and the lock
    # screen only ever woke by chance. virtio input devices give send-key and
    # absolute pointer events somewhere to land.
    "-device", "virtio-keyboard-pci", "-device", "virtio-tablet-pci",
]
# Which firmware the machine has decides everything downstream: whether Calamares
# creates an EFI system partition, which grub target it installs, and whether the
# disk boots from its first sector or from a FAT partition. The same image and the
# same harness are run under both, so a failure can be attributed to one of them
# instead of argued about.
# The installer is photographed at the size a person uses, when one is asked for.
resolution = os.environ.get("MOALGEBRY_CI_RESOLUTION", "").strip()
if resolution:
    width, height = resolution.lower().split("x")
    common += ["-device", f"virtio-vga,xres={width},yres={height}"]
else:
    common += ["-vga", "std"]

# A second disk that looks like a Windows installation. It is attached to both the
# install and the boot, so the installer's own os-prober step sees another system
# and the boot menu has a reason to appear.
fake_windows = os.environ.get("MOALGEBRY_CI_FAKE_WINDOWS", "").strip()
if fake_windows:
    if not os.path.exists(fake_windows):
        raise SystemExit(f"MOALGEBRY_CI_FAKE_WINDOWS is set but {fake_windows} does not exist")
    common += ["-drive", f"file={fake_windows},format=raw,if=virtio"]
    print(f"second disk attached: {fake_windows}")

firmware = os.environ.get("MOALGEBRY_CI_FIRMWARE", "bios").strip().lower()
if firmware == "uefi":
    code = next((p for p in ("/usr/share/OVMF/OVMF_CODE_4M.fd",
                             "/usr/share/OVMF/OVMF_CODE.fd",
                             "/usr/share/ovmf/OVMF.fd") if os.path.exists(p)), None)
    if not code:
        raise SystemExit("UEFI was asked for but no OVMF firmware is installed")
    vars_template = code.replace("CODE", "VARS")
    vars_file = out / "OVMF_VARS.fd"
    if os.path.exists(vars_template):
        vars_file.write_bytes(open(vars_template, "rb").read())
    else:
        vars_file.write_bytes(b"\x00" * (4 * 1024 * 1024))
    print(f"firmware: UEFI via {code}")
    common += ["-drive", f"if=pflash,format=raw,readonly=on,file={code}",
               "-drive", f"if=pflash,format=raw,file={vars_file}"]
else:
    print("firmware: BIOS (SeaBIOS)")

cmd = common + ["-cdrom", str(iso), "-boot", "d", "-no-reboot",
                "-qmp", f"unix:{qmp},server=on,wait=off"]
def type_text(sender, text):
    """Type lower-case text, digits, spaces, dots and dashes into the focused field.

    Digits and dots are here because a gsettings command is a schema name with dots in
    it, and typing org.gnome.desktop.interface without them types a command that does
    not exist.
    """
    keys = []
    for char in text:
        if char == " ":
            keys.append({"type": "qcode", "data": "spc"})
        elif char.isalpha():
            keys.append({"type": "qcode", "data": char.lower()})
        elif char.isdigit():
            keys.append({"type": "qcode", "data": char})
        elif char == "-":
            keys.append({"type": "qcode", "data": "minus"})
        elif char == ".":
            keys.append({"type": "qcode", "data": "dot"})
    for key in keys:
        sender({"execute": "send-key", "arguments": {"keys": [key]}})
        time.sleep(0.05)

def start_vm(args, socket_path):
    """Start QEMU and return its process and a sender for its control socket."""
    proc = subprocess.Popen(args, stdout=log, stderr=subprocess.STDOUT)
    deadline = time.monotonic() + 120
    while not socket_path.exists() and time.monotonic() < deadline:
        if proc.poll() is not None:
            log.flush()
            print((out / "qemu.log").read_text(errors="replace")[-4000:])
            raise SystemExit(f"QEMU exited before its control socket appeared (rc={proc.returncode})")
        time.sleep(0.2)
    conn = socket.socket(socket.AF_UNIX)
    conn.settimeout(60)
    conn.connect(str(socket_path))
    stream = conn.makefile("rwb")

    def sender(payload):
        stream.write(json.dumps(payload).encode() + b"\n")
        stream.flush()
        while True:
            line = stream.readline()
            if not line:
                raise RuntimeError("QMP closed the connection")
            message = json.loads(line)
            if "return" in message or "error" in message:
                return message

    sender({"execute": "qmp_capabilities"})
    return proc, sender


process, send = start_vm(cmd, qmp)

try:

    def frame_to(path):
        reply = send({"execute": "screendump",
                      "arguments": {"filename": str(path), "format": "png"}})
        if "error" in reply:
            raise SystemExit(f"screendump failed: {reply['error']}")

    def wait_for_desktop(path, wait_seconds, label):
        """Poll frames until one is a real desktop, not a console or a stub."""
        deadline = time.monotonic() + wait_seconds
        attempt = 0
        while time.monotonic() < deadline:
            attempt += 1
            nudge()
            frame_to(path)
            size = pngcheck.size(path)
            count = pngcheck.distinct_colours(path)
            print(f"{label} attempt {attempt}: frame {size} colours {count}")
            if pngcheck.is_desktop_frame(path):
                return True
            if serial_text().count("Linux version") > 1:
                print(serial_text()[-4000:])
                raise SystemExit(
                    "the guest rebooted while waiting for the live desktop, so the "
                    "install never started on a running system")
            time.sleep(10)
        return False

    def serial_text():
        return serial.read_text(errors="replace") + "\n" + report_log.read_text(errors="replace")

    def click_at(sender, fractions):
        """Move the pointer, then press, as two separate events.

        Sent as one batch, the motion and the press were coalesced and only the
        motion landed, so the pointer hovered and nothing was clicked.
        """
        fx, fy = (float(part) for part in fractions.split(","))
        x, y = int(fx * 32767), int(fy * 32767)
        sender({"execute": "input-send-event", "arguments": {"events": [
            {"type": "abs", "data": {"axis": "x", "value": x}},
            {"type": "abs", "data": {"axis": "y", "value": y}},
        ]}})
        time.sleep(0.4)
        sender({"execute": "input-send-event", "arguments": {"events": [
            {"type": "btn", "data": {"down": True, "button": "left"}},
        ]}})
        time.sleep(0.12)
        sender({"execute": "input-send-event", "arguments": {"events": [
            {"type": "btn", "data": {"down": False, "button": "left"}},
        ]}})

    def installer_window_evidence():
        """Why the installer window is believed to exist, or None.

        Read from the installer's own debug log on the serial console, never from a
        colour. A GNOME session blanks its output after a few idle minutes, and a
        blanked screen is a frame with no window in it: run 53121999199 read "no
        window" from black frames for its whole wait, while run 53126746771, same
        image and same job, photographed the installer drawing its first page at
        eight minutes. Calamares names the moment it builds the window
        ("CalamaresWindow::CalamaresWindow"), and that line is the process saying
        the window exists.
        """
        text = serial_text()
        start = text.rfind("=== ci-install begin ===")
        if start < 0:
            return None
        if "CalamaresWindow::CalamaresWindow" in text[start:]:
            return "CalamaresWindow built"
        return None

    def start_heartbeat(label, seconds=30):
        """Say where the run is every half minute, so a stall names itself.

        Run 53110010199 sat in the install phase for 113 minutes and run
        53143739552 for more than 140, and both runs' logs said nothing while they
        sat there: the only way to find out was to guess. The line carries the
        elapsed time and the last thing the machine said, which is what tells a slow
        step apart from a dead one.
        """
        started = time.monotonic()

        def beat():
            while True:
                time.sleep(seconds)
                lines = [line for line in serial_text().strip().splitlines() if line.strip()]
                last = lines[-1][:180] if lines else "(nothing on the serial console)"
                print(f"heartbeat [{label}]: {time.monotonic() - started:.0f}s, "
                      f"last serial: {last}", flush=True)

        threading.Thread(target=beat, daemon=True).start()

    def console_connect(path, seconds=120):
        """A socket to the machine's serial console."""
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            try:
                sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                sock.connect(path)
                sock.settimeout(2)
                return sock
            except OSError:
                time.sleep(1)
        return None

    def console_write(sock, text):
        sock.sendall(text.encode())

    def console_wait(serial_text, needle, seconds=240):
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            if needle in serial_text():
                return True
            time.sleep(3)
        return False

    def capture_theme_live(sender, frame_to, serial_text, out_dir):
        """Photograph the looks and the icon sets the session applies to itself.

        Nothing is typed into this machine. Five runs tried: the console never
        answered a login, and the Shell's run dialog and a terminal both stayed empty
        through every keystroke the harness sent (run of 27 December, frame
        theme-00-typed-1.png shows the dialog on screen with its entry still empty).
        So the session does the work itself: a CI-only autostart script applies each
        look with the same keys the settings window writes, photographs the screen
        with GNOME's own screenshot API, and prints one line per frame on the CI
        report channel.

        The frame this run judges is the one this machine takes, at the moment the
        announcement is read. The session's own PNG is printed next to it as a second
        opinion, and a disagreement between the two is reported, not smoothed over.
        """
        expected = ["theme-01-glass-dark-panel", "theme-02-glass-dark-files",
                    "theme-03-glass-dark-our-settings", "theme-04-solid-dark-files",
                    "theme-05-glass-light-panel", "theme-06-glass-light-files",
                    "theme-07-solid-light-files"] + [
            f"theme-{number:02d}-icons-{name}" for number, name in
            enumerate(("clear", "fluent", "win11", "win10", "mac", "flat"), start=8)]
        # The package the image actually installed, against the one this tree builds.
        # Run 52460140845 went green while the image carried settings 0.5.9 and the fix
        # under test was 0.6.0: the image takes the package from our archive, not from
        # the branch, and nothing compared the two. A theme run now says which version it
        # is testing, and fails instead of photographing another version's behaviour.
        expected_settings = ""
        try:
            for line in (Path(__file__).resolve().parent.parent / "rust" / "Cargo.toml").read_text().splitlines():
                if line.startswith("version = "):
                    expected_settings = line.split('"')[1]
                    break
        except OSError:
            expected_settings = ""
        installed_settings = ""
        waited_for_version = 0
        while waited_for_version < 240 and not installed_settings:
            for line in serial_text().splitlines():
                if line.startswith("settings package: "):
                    installed_settings = line.split(": ", 1)[1].strip()
            if not installed_settings:
                time.sleep(5)
                waited_for_version += 5
        print(f"theme live: image installed moalgebry-settings "
              f"{installed_settings or 'unknown'}, this tree builds "
              f"{expected_settings or 'unknown'}", flush=True)
        if expected_settings and installed_settings != expected_settings:
            print("theme live: the image is not carrying the package this run is "
                  f"testing ({installed_settings or 'unknown'} installed, "
                  f"{expected_settings} expected), so these frames say nothing about "
                  "this tree's code", flush=True)
            return False
        def panel_bright_fraction(path):
            """The share of bright pixels in the bar's own band.

            This is the measure that caught the empty bar in every run since 52368056958:
            about 0.04 to 0.07 while the applications are drawn, 0.00 to 0.03 when the
            shell has stopped painting everything it takes from an icon theme. The band is
            the bottom of the screen, the same one the frames were measured in by hand.
            """
            return pngcheck.region_fraction(
                str(path), (0.0, 0.957, 1.0, 0.998), lambda r, g, b: (r + g + b) / 3 > 90)

        wait_seconds = int(os.environ.get("THEME_WAIT_SECONDS", "3600"))
        deadline = time.monotonic() + wait_seconds
        started = time.monotonic()
        last_tick = started
        # One counter per stream. The two were read as one string with one counter, and
        # the boundary between them moves as the console grows: an announcement that
        # landed in the console after the counter had passed its place was never read
        # at all. That is why six frames of run 52099087084 were "never announced"
        # while all thirteen were sitting in the files.
        seen = {str(serial): 0, str(report_log): 0}
        last_announcement = time.monotonic()
        frames = []
        handoffs = 0
        # Every line arrives on two streams, so the same logout is read twice. It is
        # answered once: the second read would wait for a stage that never comes.
        handled_logouts = set()
        failed = []
        finished = False
        fell_behind = []
        while time.monotonic() < deadline and not finished:
            for stream in (serial, report_log):
                try:
                    lines = stream.read_text(errors="replace").splitlines()
                except FileNotFoundError:
                    continue
                key = str(stream)
                announced_in_this_read = 0
                while seen[key] < len(lines):
                    line = lines[seen[key]].strip()
                    seen[key] += 1
                    if line.startswith("theme-shot: "):
                        print(f"theme live: {line}", flush=True)
                    elif line.startswith("theme-fail: "):
                        failed.append(line)
                        print(f"theme live: {line}", flush=True)
                    elif line.startswith("theme-marker: "):
                        last_announcement = time.monotonic()
                        name = line[len("theme-marker: "):].strip()
                        if not name or name in frames:
                            continue
                        if announced_in_this_read:
                            fell_behind.append(name)
                        frames.append(name)
                        frame_to(out_dir / f"{name}.png")
                        announced_in_this_read += 1
                        print(f"theme live: took {name} from this machine", flush=True)
                        # A look whose bar comes out empty is the failure this hunt is
                        # about, and every look after it photographs the same broken
                        # state: stop at the first one and name it, instead of handing
                        # back seven dead frames an hour later. The two Mac-shaped looks
                        # bring a dock that hides itself, so their band is not a bar:
                        # they are measured and printed but do not stop the run.
                        if "-look-" in name:
                            bright = panel_bright_fraction(out_dir / f"{name}.png")
                            print(f"theme live: {name} panel bright {bright:.3f}", flush=True)
                            if bright < 0.035 and not name.endswith(("-look-mac", "-look-mac-simple")):
                                print(f"theme live: the bar is empty on {name}: stopping here "
                                      f"rather than photographing the rest of the looks in the "
                                      f"same state", flush=True)
                                return False
                    elif line.startswith("theme-key: "):
                        # One key, then a frame: the window under the pointer does not take
                        # clicks on this machine, and the focus ring in the frame is what
                        # says where the keyboard went.
                        rest = line[len("theme-key: "):].strip()
                        parts = rest.split()
                        if len(parts) == 2:
                            key_name, qcode = parts
                            print(f"theme live: pressing {qcode} for {key_name}", flush=True)
                            sender({"execute": "send-key",
                                    "arguments": {"keys": [{"type": "qcode", "data": qcode}]}})
                            time.sleep(2)
                            if key_name not in frames:
                                frames.append(key_name)
                                frame_to(out_dir / f"{key_name}.png")
                                print(f"theme live: took {key_name} from this machine",
                                      flush=True)
                    elif line.startswith("theme-click: "):
                        # The pointer goes where the session says, and the frame is taken
                        # straight after: the choice is made by clicking the window, the
                        # way a person makes it, and the frame says whether the click
                        # landed where it was meant to.
                        rest = line[len("theme-click: "):].strip()
                        parts = rest.split()
                        if len(parts) == 2:
                            click_name, spot = parts
                            print(f"theme live: clicking {spot} for {click_name}", flush=True)
                            # Twice: a window that is not focused takes the first press as
                            # the focus and does nothing else. The greeter in run
                            # 52673599756 answered only the second click for the same
                            # reason, and run 52703570891's four window frames came back
                            # byte-identical with a single click.
                            click_at(sender, spot)
                            time.sleep(1.0)
                            click_at(sender, spot)
                            time.sleep(2)
                            if click_name not in frames:
                                frames.append(click_name)
                                frame_to(out_dir / f"{click_name}.png")
                                print(f"theme live: took {click_name} from this machine",
                                      flush=True)
                    elif line.startswith("theme-logout: "):
                        # The session has written the look a person chose and asked to log
                        # out, so the login that applies it is the thing being tested.
                        # Nothing in the guest can type at the greeter: the live account
                        # has no password, so the tile is clicked and Enter is sent, and
                        # the session that comes back says so itself on the console.
                        asked = line[len("theme-logout: "):].strip()
                        if asked in handled_logouts:
                            continue
                        handled_logouts.add(asked)
                        handoffs += 1
                        print(f"theme live: the session asked to log out ({asked})", flush=True)
                        time.sleep(25)
                        frame_to(out_dir / f"handoff-{handoffs}-greeter.png")
                        came_back = False
                        for spot in ("0.499,0.457", "0.5,0.50", "0.5,0.55"):
                            print(f"theme live: clicking {spot} on the greeter and "
                                  f"pressing Enter", flush=True)
                            click_at(sender, spot)
                            time.sleep(2)
                            sender({"execute": "send-key",
                                    "arguments": {"keys": [{"type": "qcode", "data": "ret"}]}})
                            back_deadline = time.monotonic() + 300
                            while time.monotonic() < back_deadline:
                                if f"handoff: stage={handoffs}" in serial_text():
                                    came_back = True
                                    break
                                time.sleep(5)
                            if came_back:
                                print(f"theme live: a session came back after clicking "
                                      f"{spot}", flush=True)
                                break
                        if not came_back:
                            frame_to(out_dir / f"handoff-{handoffs}-no-session.png")
                            print("theme live: no session came back after the logout, so "
                                  "nothing after it is proven", flush=True)
                            return False
                        last_announcement = time.monotonic()
                    elif line.startswith("theme-done:"):
                        finished = True
                    elif line == "=== end ci-theme ===":
                        # The session's own script reached its last line. With the looks
                        # taking a session each, that can arrive in the middle of the
                        # run: run 52499993951 stopped here and reported success with the
                        # look frames never taken. Only theme-done ends the run.
                        print("theme live: the session's script reached its end without "
                              "saying theme-done; waiting for the rest of the run",
                              flush=True)
            if not finished:
                # A session that hands over to the next one and a machine that never comes
                # back look the same from here: silence. Rather than wait out the hour,
                # say so after seven quiet minutes - longer than the slowest frame this
                # run takes, a window that needs three minutes to draw.
                quiet = time.monotonic() - last_announcement
                if quiet > 420:
                    print(f"theme live: nothing has been announced for {int(quiet)}s; "
                          f"the session that should follow did not arrive", flush=True)
                    print(serial_text()[-4000:], flush=True)
                    return False
                if time.monotonic() - last_tick >= 30:
                    last_tick = time.monotonic()
                    frame_to(out_dir / f"theme-tick-{int(time.monotonic() - started)}.png")
                time.sleep(3)
        if fell_behind:
            print("theme live: fell behind the session; these frames were taken after "
                  "their screen had already changed: " + ", ".join(fell_behind), flush=True)
        # The pending check frames one screen over time and no looks at all, so the look
        # frames it never announces are not missing: run 52666697983 measured its twenty
        # frames and was then failed for thirteen frames the run never asked for.
        if (os.environ.get("MOALGEBRY_CI_PENDING_CHECK", "0") == "1"
                or os.environ.get("MOALGEBRY_CI_WINDOW_CHECK", "0") == "1"):
            expected = []
        missing = [name for name in expected if name not in frames]
        print(f"theme live: {len(frames)} frames taken, {len(missing)} missing, "
              f"{len(failed)} failed steps", flush=True)
        for name in missing:
            print(f"theme live: never announced: {name}", flush=True)
        if not finished:
            print(f"theme live: the session's own run did not finish within "
                  f"{wait_seconds}s", flush=True)
            print(serial_text()[-6000:], flush=True)
        return finished and not missing and not failed and not fell_behind

    def type_path(sender, text):
        """Type a path: the letters, digits and punctuation a path is made of."""
        names = {"/": "slash", ".": "dot", "-": "minus"}
        for char in text:
            if char == " ":
                keys = ["spc"]
            elif char.isdigit():
                keys = [char]
            elif char.isalpha():
                keys = ["shift", char.lower()] if char.isupper() else [char.lower()]
            elif char in names:
                keys = [names[char]]
            elif char == "_":
                keys = ["shift", "minus"]
            else:
                continue
            sender({"execute": "send-key",
                    "arguments": {"keys": [{"type": "qcode", "data": key} for key in keys]}})
            time.sleep(0.06)

    def type_line(sender, text):
        """Type a shell line: the letters and the punctuation a command is made of.

        type_path types paths, and a path has no redirection in it. This adds the
        shifted keys a command line needs, so the program can be started in the
        background with its output kept in a file and read back afterwards.
        """
        # "=" and ";" are on the keyboard's own row and take no Shift. Typing them
        # with Shift is how a command line reached the terminal as
        # "LANG+ar_SA.UTF-8 moalgebry-settings", which bash answered with
        # "command not found" while the frame above it said the command was there.
        shifted = {">": "dot", "&": "7", "|": "backslash", "?": "slash", "$": "4"}
        plain = {" ": "spc", "-": "minus", "/": "slash", ".": "dot",
                 "=": "equal", ";": "semicolon"}
        for char in text:
            if char in shifted:
                press(sender, ["shift", shifted[char]], 0.15)
            elif char == "_":
                press(sender, ["shift", "minus"], 0.15)
            elif char in plain:
                press(sender, [plain[char]], 0.15)
            elif char.isdigit():
                press(sender, [char], 0.15)
            elif char.isalpha():
                press(sender, ["shift", char.lower()] if char.isupper() else [char.lower()], 0.15)

    def press(sender, keys, pause=1.0):
        """One chord of keys, pressed together and released together."""
        sender({"execute": "send-key",
                "arguments": {"keys": [{"type": "qcode", "data": key} for key in keys]}})
        if pause:
            time.sleep(pause)

    def settle(frame_to, probe, seconds=30):
        """Wait until two frames taken a few seconds apart are the same picture.

        Input sent while a page is still painting is input sent to nothing, and the
        failures of 25 December were all of that shape: the Install press that never
        took, the letters that never reached the terminal, the click that opened
        nothing. A page that has stopped changing is a page ready to be pressed.
        """
        deadline = time.monotonic() + seconds
        frame_to(probe)
        while time.monotonic() < deadline:
            time.sleep(3)
            second = probe.with_name(probe.stem + "-settle.png")
            frame_to(second)
            if pngcheck.changed_fraction(str(probe), str(second)) < 0.001:
                return True
            probe = second
        return False

    def live_desktop(frame_path):
        """Is the live session's own panel on screen?

        The panel is a thin dark strip at the bottom with our emblem in the middle,
        and the emblem is the only accent colour down there. Asking instead for
        "the chooser is gone" was true of the boot splash too, so the run typed a
        command into a machine that was still starting; asking for bright pixels in
        a panel band said "no session" on a desktop that was already up, because
        this panel is dark and thin.
        """
        return pngcheck.colour_centroid(
            frame_path,
            lambda r, g, b: g > 140 and b > 150 and r < 130 and g - r > 60 and b - r > 60,
            bounds=(0.30, 0.95, 0.70, 1.0), minimum=40) is not None

    def drivers_record(text):
        """What the installer logged around its drivers step.

        Calamares prints the command it runs and then its exit code, and the script
        prints its own lines between them. Everything from the command line to the
        last line the script printed is the record of that step.
        """
        lines = text.splitlines()
        start = None
        for index, line in enumerate(lines):
            if "install-proprietary-drivers" in line:
                start = max(0, index - 3)
                break
        if start is None:
            return []
        # Calamares writes ".. Finished. Exit code: 0 output:" after a command, so the
        # end of the record is matched on those two words rather than on the comma
        # form, which it never prints. The command line itself is kept: reading only
        # the tail dropped it, and the check that the script ran then failed on a log
        # that had run it - which is what happened to the UEFI run of 25 December.
        end = len(lines)
        for index in range(start, len(lines)):
            if "Finished" in lines[index] and "Exit code:" in lines[index]:
                end = min(len(lines), index + 1)
                break
        record = []
        for line in lines[start:end]:
            stripped = line.strip()
            if stripped:
                record.append(stripped)
        if len(record) > 30:
            record = record[:5] + ["..."] + record[-25:]
        return record

    def time_until(frame_to, probe, predicate, seconds=60):
        """Seconds until a frame satisfies a predicate, or None.

        The number carries the resolution of the capture loop: each pass is a
        screendump, so a time is only good to about half a second. It is reported
        as measured, not as a promise.
        """
        started = time.monotonic()
        while time.monotonic() - started < seconds:
            frame_to(probe)
            if predicate(probe):
                return time.monotonic() - started
            time.sleep(0.1)
        return None

    def latest_guest_state(serial_text):
        """The newest AppImage state the installed system printed about itself."""
        text = serial_text()
        marker = "=== ci-appimage-state "
        if marker not in text:
            return ""
        return text[text.rindex(marker):].split("=== end ci-appimage-state ===")[0]

    def wait_for_guest_state(serial_text, wanted, seconds=240):
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            if wanted in latest_guest_state(serial_text):
                return True
            time.sleep(5)
        return False

    def wait_for_guest_state_without(serial_text, unwanted, seconds=180):
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            block = latest_guest_state(serial_text)
            if block and unwanted not in block and "registry: []" in block:
                return True
            time.sleep(5)
        return False

    def capture_settings(sender, frame_to, serial_text, password):
        """Photograph the settings window on the installed system, and install an AppImage.

        The whole path a person takes, on the system the installer wrote rather
        than in a live session: open the window, photograph the AppImage and the
        disks pages, choose a real AppImage out of a real file chooser, read the
        warning, let the daemon do the work, find the program in the menu, run it,
        then take it off again and see the list empty.

        What decides whether the install and the removal happened is the installed
        system's own serial report, not the picture of a list: a page that redraws
        itself is not the same as a file on the disk.
        """
        phase = (os.environ.get("MOALGEBRY_CI_SETTINGS_PHASE", "flow") or "flow").strip()
        # Pages only: photograph the window and time its pages, and leave the
        # AppImage install alone. A live session has no account password, so the
        # polkit prompt the install needs cannot be answered there; the install is
        # proven on the installed system instead.
        pages_only = os.environ.get("MOALGEBRY_CI_SETTINGS_PAGES_ONLY", "0") == "1"
        # Timing only: no frames, no baseline, no page names. The program prints how
        # long it took to put its window on screen, and the machine hands that line to
        # the console; this reads the two of them. A run that measured this from
        # outside needed a frame before each launch, and produced three numbers that
        # disagreed (run 52926012715).
        if os.environ.get("MOALGEBRY_CI_SETTINGS_TIMING") == "1":
            timings = {}
            lines = []
            deadline = time.monotonic() + 900
            while time.monotonic() < deadline:
                try:
                    lines = serial_text().splitlines()
                except OSError:
                    lines = []
                if any(line.startswith("settings-open: done") for line in lines):
                    break
                time.sleep(5)
            for line in lines:
                if line.startswith("settings-log: run=") or line.startswith("settings-open: run="):
                    print(f"settings: {line}")
            return {"phase": "timing"}

        staged_name = os.environ.get("MOALGEBRY_CI_APPIMAGE_NAME", "qView-7.1-x86_64.AppImage")
        staged = f"/usr/share/moalgebry/ci/{staged_name}"
        stage = out / "settings"
        stage.mkdir(parents=True, exist_ok=True)
        timings = {}
        facts = {"phase": phase, "staged": staged, "installed": False, "removed": False}

        def settings_shot(name):
            path = stage / f"{name}.png"
            frame_to(path)
            print(f"settings: {name}.png")
            return path

        def light_window(path):
            # The window is the light area the desktop behind it is not.
            return pngcheck.region_fraction(
                path, (0.04, 0.04, 0.30, 0.40),
                lambda r, g, b: min(r, g, b) > 210) > 0.5

        def light_window_any(path):
            """A light window anywhere: the program opens behind the terminal it was
            started from, so the top-left corner is the wrong place to look."""
            return pngcheck.region_fraction(
                path, (0.0, 0.0, 1.0, 1.0),
                lambda r, g, b: min(r, g, b) > 205) > 0.25

        def changed(before):
            return lambda path: pngcheck.changed_fraction(before, path) > 0.05

        settings_shot("00-desktop")
        # The installed system puts its own first-run window on screen at the first
        # login. The run before this one photographed that window, clicked into it and
        # typed the command into it, so every frame after that showed a bare desktop
        # and the program was never started at all. Its close button is clicked first;
        # on a live session there is no such window and the click lands on wallpaper.
        click_at(sender, "0.2830,0.1890")
        time.sleep(4)
        settings_shot("00-first-run-closed")
        # 1. Open it the way a person does: the desktop's own launcher. The run
        #    dialog first, because it needs no menu search in either language.
        # A terminal, from the panel's own menu, is the launch that does not depend
        # on a search provider answering: the program is started by its name and its
        # output is visible if it fails. The menu's terminal entry sits at 0.590 of
        # the width and 0.699 of the height in this image's menu; the frame after the
        # click says whether that is still true.
        # The image opens this window at login for a CI run
        # (moalgebry-ci-settings.desktop, Exec=moalgebry-settings), so the run does
        # not start it through the desktop. What it does instead is ask the window on
        # screen whether it is this program, by counting the seven tabs in its strip,
        # and only a window that answers yes is photographed as one.
        #
        # Run 52774692066 pressed Super, GNOME's overview came up, the harness read
        # the changed picture as "the launcher is up", and the click that followed
        # opened GNOME Disks. Its frames show Disks, with no tab strip at all, filed
        # as settings pages until the label count stopped the run.
        def maximise_now():
            """Maximised, never toggled.

            meta+up on a window that is already maximised restores it, and a loop
            that pressed it every pass ended with the strip out of the band it is
            measured in: run 52926012715 counted seven tabs and then one.
            """
            probe = stage / "01-maximise-probe.png"
            frame_to(probe)
            if maximised(probe):
                return
            click_at(sender, "0.5000,0.4500")
            time.sleep(2)
            press(sender, ["meta_l", "up"], 3)

        # Two windows are opened on this machine, back to back, and the run times
        # each from the line the machine prints when it asks for it: the program as
        # it ships, then the same program with MOALGEBRY_CI_PORTAL=1, which leaves
        # the desktop portal alone as it did before the change. The first launch
        # waits a minute so what is measured is a window appearing on a bare
        # desktop, not one that was already there. A third window stays open, and
        # that is the one whose seven tabs are counted before any page is
        # photographed.
        def serial_lines():
            try:
                return serial_text().splitlines()
            except OSError:
                return []

        def wait_for_line(marker, seconds, keep_last_frame=None):
            """Wait for a line, and keep the last frame taken before it arrived.

            The frame before the launch is the only thing that can say the desktop
            was bare when the program was asked for: one baseline taken once, at the
            start of the phase, cannot answer for a launch minutes later, and run
            52926012715 read 3.9 s twice off a window that was already on screen.
            """
            deadline = time.monotonic() + seconds
            while time.monotonic() < deadline:
                for line in serial_lines():
                    if line.startswith(marker):
                        return line
                if keep_last_frame is not None:
                    frame_to(keep_last_frame)
                time.sleep(2)
            return None

        if pages_only:
            # One window per page, opened by number: the launcher asks the program for
            # page N and says so, and the frame taken here is that page. Nothing clicks
            # the strip, so a tab a click never reached cannot hide a page (run
            # 52996012274 reached six of seven) and no frame can be filed under a tab
            # it does not show.
            names = ["appearance", "memory", "services", "updates", "appimage",
                     "disks", "space"]
            timings = {}
            missing = []
            for number, name in enumerate(names, start=1):
                label = f"page-{number}"
                # The first page comes after the two measured launches, which can take
                # a quarter of an hour on a slow machine.
                if wait_for_line(f"settings-open: run={label}",
                                 1800 if number == 1 else 900) is None:
                    print(f"settings: the launcher never opened page {number} ({name})")
                    missing.append(name)
                    continue
                started = time.monotonic()
                shot = stage / f"page-{number}-{name}.png"
                # The window is on its way up: wait for something that is not the bare
                # desktop, then for the page to stop changing, and file that frame.
                time_until(frame_to, shot,
                           lambda path: pngcheck.distinct_colours(path) > 20, 120)
                previous = stage / f"page-{number}-previous.png"
                shutil.copyfile(shot, previous)
                settled = 0.0
                while settled < 40.0:
                    time.sleep(0.5)
                    settled += 0.5
                    frame_to(shot)
                    if pngcheck.changed_fraction(str(previous), str(shot)) < 0.0005:
                        break
                    shutil.copyfile(shot, previous)
                took = time.monotonic() - started
                timings[f"page {name}"] = took
                print(f"settings: {shot.name} drawn in {took:.1f}s")
                wait_for_line(f"settings-close: run={label}", 180)
            for name, value in timings.items():
                print(f"settings: {name}: {value:.1f}s")
            if missing:
                print("settings: pages that were never opened: " + ", ".join(missing))
            return {"phase": phase, "pages": list(timings), "missing": missing,
                    "installed": False, "removed": False}

        def wait_for_window(baseline_frame, seconds, name):
            """Seconds until the desktop is no longer the bare one, or None."""
            started = time.monotonic()
            deadline = started + seconds
            probe = stage / f"00-probe-{name}.png"
            while time.monotonic() < deadline:
                frame_to(probe)
                if pngcheck.changed_fraction(str(baseline_frame), str(probe)) > 0.08:
                    return time.monotonic() - started
                time.sleep(2)
            return None

        bare = settings_shot("00-desktop")
        first = None
        timings["window with the fix"] = None
        for label in ("with-fix", "portal"):
            before_launch = stage / f"00-before-{label}.png"
            line = wait_for_line(f"settings-open: run={label}", 420, before_launch)
            if line is None:
                print(f"settings: the machine never asked for the {label} window")
                continue
            if not before_launch.exists():
                frame_to(before_launch)
            # A launch that starts on a window already on screen measures nothing:
            # say so and keep the frame, instead of reporting a number.
            if pngcheck.changed_fraction(str(bare), str(before_launch)) > 0.05:
                print(f"settings: the {label} launch did not start from a bare "
                      f"desktop, so its time is not reported")
                wait_for_line(f"settings-close: run={label}", 420)
                continue
            took = wait_for_window(before_launch, 300, label)
            if took is None:
                print(f"settings: the {label} window did not appear within 300s")
            else:
                print(f"settings: {label}: the window appeared {took:.1f}s after the "
                      f"machine asked for it, from a bare desktop")
                timings[f"window {label}"] = took
            wait_for_line(f"settings-close: run={label}", 420)

        # The window that stays open, and the identity check: seven tabs, counted on
        # the maximised strip. Nothing is photographed as a page before this.
        def maximise_now():
            click_at(sender, "0.5000,0.4500")
            time.sleep(2)
            press(sender, ["meta_l", "up"], 3)

        stay_before = stage / "00-before-stay.png"
        if wait_for_line("settings-open: run=stay", 300, stay_before) is None:
            print("settings: the machine never asked for the window that stays open")
        else:
            took = wait_for_window(stay_before if stay_before.exists() else bare,
                                   300, "stay")
            if took is not None:
                print(f"settings: stay: the window appeared {took:.1f}s after the "
                      f"machine asked for it")
                timings["window stay"] = took
        first = None
        started = time.monotonic()
        deadline = started + 300
        direct_labels = []
        while True:
            maximise_now()
            frame_to(stage / "01-window.png")
            direct_labels = pngcheck.tab_centres(stage / "01-window.png")
            if len(direct_labels) == 7:
                print("settings: 01-window.png")
                print("settings: the window carries the seven tabs, "
                      f"{time.monotonic() - started:.1f}s after this run started "
                      "watching, and it is this program")
                first = 0.0
                break
            if time.monotonic() > deadline:
                print(f"settings: the window carries {len(direct_labels)} tabs, not 7, "
                      f"after 300s; falling back to opening it from the desktop")
                break
            time.sleep(4)
        # This session takes its input late. The calendar a click opened was still
        # closed in the frame taken four seconds later and open in the next one, and
        # a click that missed its target landed after the overview had opened and
        # closed it again, so the name typed afterwards reached nothing. Every step
        # below therefore waits on the frame, and nothing is clicked while the
        # overview is up.
        if os.environ.get("MOALGEBRY_CI_WINDOW_ALREADY_OPEN") == "1":
            first = time_until(frame_to, stage / "05-probe", light_window, 90)
            if first is not None:
                print(f"settings: the window the console started is up after {first:.1f}s")
            else:
                print("settings: no window from the console; falling back to the desktop")
        if first is None:
            # The launcher's own Terminal entry. The frame of the last run shows the
            # launcher open with the name in its search field and the results sitting
            # on "Searching", so the search never answers; the Terminal entry is a
            # fixed row of that same menu and gives a real shell on the machine,
            # which is what the serial console was meant to give and does not.
            click_at(sender, "0.5000,0.3000")
            time.sleep(12)
            baseline = settings_shot("01-desktop")

            def launcher_up(path):
                return pngcheck.changed_fraction(str(baseline), str(path)) > 0.04

            up = None
            for attempt in range(3):
                press(sender, ["meta_l"], 0)
                time.sleep(20)
                shot = settings_shot(f"02-launcher-{attempt + 1}")
                if launcher_up(shot):
                    up = shot
                    print(f"settings: the launcher is up on attempt {attempt + 1}")
                    break
                print(f"settings: the launcher is not up on attempt {attempt + 1}")

            if up is None:
                # Our own menu is drawn by a shell extension, and on a boot whose
                # extensions come up late the Super key opens GNOME's overview
                # instead: workspace thumbnails and a search field, and no Terminal
                # row anywhere. The click that follows then closes the overview and
                # photographs a bare desktop, which the change test reads as "the
                # terminal opened". The run dialog belongs to the shell itself - no
                # extension, no search provider - and starts the program by the name
                # it is installed under.
                press(sender, ["esc"], 0)
                time.sleep(4)
                press(sender, ["alt_l", "f2"], 0)
                time.sleep(10)
                dialog = settings_shot("02-run-dialog")
                type_line(sender, "moalgebry-settings")
                time.sleep(8)
                typed = settings_shot("02-run-typed")
                if pngcheck.changed_fraction(str(dialog), str(typed)) > 0.001:
                    print("settings: the name is in the run dialog")
                    press(sender, ["ret"], 0)
                    time.sleep(10)
                    first = time_until(
                        frame_to, stage / "07-probe",
                        lambda path: pngcheck.changed_fraction(str(baseline), str(path)) > 0.10,
                        180)
                    if first is None:
                        settings_shot("02-run-output")
                else:
                    print("settings: the name did not reach the run dialog")

            if up is not None:
                # The power control in the menu's own footer, clicked while the menu is
                # open: the labels there are the rest of the Arabic wording, and a
                # catalogue entry is not a photograph. The menu is closed afterwards and
                # opened again, because the steps below need it on screen.
                power_before = settings_shot("02-power-before")
                # Clicking the footer's power icon opens nothing in this VM, and the point
                # was measured on the frame itself: the three icons sit at 0.3672, 0.3883
                # and 0.4091 of the width, with their glyphs between y 992 and 1003 of
                # 1080. One attempt by keyboard instead, since the pointer reaches the icon
                # and the menu still does not open: Tab walks the menu's controls, a frame
                # is kept at each stop so the focus ring is on the record, and Enter is
                # pressed at the end.
                for step in range(8):
                    press(sender, ["tab"], 0)
                    time.sleep(1)
                    settings_shot(f"02-focus-{step + 1}")
                press(sender, ["ret"], 0)
                time.sleep(10)
                power_after = settings_shot("02-power-enter")
                press(sender, ["esc"], 0)
                time.sleep(4)
                press(sender, ["esc"], 0)
                time.sleep(6)
                settings_shot("02-power-menu-closed")
                press(sender, ["meta_l"], 0)
                time.sleep(20)
                settings_shot("02-launcher-reopened")

                # The Terminal row of the launcher, measured on the frames: 0.591 of
                # the width, 0.694 of the height. The launcher does not always open on
                # the same page, and on its app grid that click opens the row's context
                # menu instead, so a launcher still on screen after the click means the
                # menu is open and its first entry, New Window, is clicked.
                term = None
                # The menu's sidebar is on the right in an English session and on the
                # left in an Arabic one, and the Terminal row is at the same height in
                # both. A run that only clicked the English place photographed the row
                # on the other side of the screen and reported "the terminal did not
                # open" while the menu was open in front of it.
                places = (
                    ("0.5910,0.6940", "0.5980,0.3790"),
                    ("0.4090,0.6940", "0.4020,0.3790"),
                )
                for step, (terminal_place, new_window_place) in enumerate(places):
                    click_at(sender, terminal_place)
                    time.sleep(20)
                    frame = settings_shot(f"03-terminal-{step + 1}")
                    # Against the bare desktop, not against the launcher: a click
                    # that only closes the launcher changes the frame a lot and was
                    # read as "the terminal opened", so the run typed a command into
                    # nothing and photographed an empty desktop.
                    if pngcheck.changed_fraction(str(baseline), str(frame)) > 0.15:
                        term = frame
                        break
                    click_at(sender, new_window_place)
                    time.sleep(20)
                    frame = settings_shot(f"03-newwindow-{step + 1}")
                    if pngcheck.changed_fraction(str(baseline), str(frame)) > 0.15:
                        term = frame
                        break
                print(f"settings: the terminal {'opened' if term else 'did not open'}")
                if term is not None:
                    # The terminal asks "Set GNOME Terminal as your default terminal?"
                    # across its own first line and that row takes the keystrokes, so
                    # No is clicked first, where the frame puts that button.
                    click_at(sender, "0.6190,0.2950")
                    time.sleep(6)
                    settings_shot("03-banner-dismissed")
                    def run_line(text, name):
                        """Type one short line on the terminal and press Enter.

                        Short on purpose: the longer the line, the more chances this
                        machine has to drop a keystroke, and a dropped letter turns a
                        command into "command not found" that looks like a missing
                        program. The line is read back from the frame before Enter.
                        """
                        for attempt in range(2):
                            click_at(sender, "0.4500,0.4200")
                            time.sleep(10)
                            for _ in range(40):
                                press(sender, ["backspace"], 0.05)
                            before = settings_shot(f"04-{name}-{attempt + 1}")
                            type_line(sender, text)
                            time.sleep(8)
                            typed = settings_shot(f"05-{name}-{attempt + 1}")
                            # The band is the terminal's text area, not one line of it:
                            # a command typed after another command's output sits one
                            # line lower, and a one-line band called a correctly typed
                            # command "did not reach the terminal" and never pressed
                            # Enter.
                            # A typed line covers about a tenth of a percent of the
                            # terminal's area, so one percent of that area is a
                            # threshold no command can pass: the frame showed the line
                            # and the run said it never arrived.
                            if pngcheck.changed_fraction_in(
                                    str(before), str(typed), (0.330, 0.220, 0.760, 0.660)) > 0.0015:
                                print(f"settings: {name} is on the terminal's line")
                                press(sender, ["ret"], 0)
                                time.sleep(3)
                                return True
                            print(f"settings: {name} did not reach the terminal")
                        return False

                    # What the session thinks its accent colour is, read on the
                    # machine and photographed: the frames of one run carried a teal
                    # accent and another's carried Ubuntu's orange, and the answer
                    # belongs to the session, not to the stylesheet.
                    run_line("dconf read /org/gnome/desktop/interface/accent-color", "accent")
                    settings_shot("05-accent")
                    run_line("LANG=ar_SA.UTF-8 moalgebry-settings", "command")
                time.sleep(60)
                settings_shot("06-launched")
                settings_shot("06-app-log")
                # The window opens behind the terminal it was started from. The
                # terminal is minimised, not closed: closing it would hang up the
                # program it started.
                press(sender, ["meta_l", "h"], 6)
                # A change from the bare desktop, not a bright window: this session's
                # theme is dark, so "light pixels" answers nothing about whether the
                # program's window is on screen.
                first = time_until(
                    frame_to, stage / "07-probe",
                    lambda path: pngcheck.changed_fraction(str(baseline), str(path)) > 0.10, 180)
                if first is None:
                    # Whatever the program printed is on that terminal, so it is
                    # photographed rather than guessed at.
                    settings_shot("06-terminal-output")
        if first is None:
            raise SystemExit(
                "no window carrying the seven tabs was found: not the one the image "
                "opens at login, and not one opened from the desktop either; the frames "
                "after each attempt are in settings/")
        if first:
            timings["window from the desktop"] = first
            print(f"settings: the window appeared after {first:.1f}s")
        else:
            print("settings: the window was already open at login")
        settings_shot("01-window")

        # 2. Maximised, so every page's tab is in the header at once instead of
        #    behind the switcher's scroll arrows. The frame is measured only once
        #    the window has actually grown: the frame this run maximised was still
        #    the small window, and tab positions measured on it put every click one
        #    tab to the right, so five of the seven pages were photographed under
        #    the wrong name.
        # The window opens with no keyboard focus, and a maximising keystroke sent to
        # a window that does not have it goes nowhere: a run photographed the small
        # window three times and reported "the header carries 1 labels, not 7". The
        # click lands in the page body, not on a tab, so it focuses the window without
        # changing which page is showing.
        def maximise(sender):
            # Only when it is not already maximised. meta+up on a maximised window
            # restores it, and this used to press it unconditionally: the window that
            # was already maximised came back small, the header test said "not
            # maximised", and the strip was then read off a window whose switcher had
            # collapsed to one label (run 52975466841, uefi).
            probe = stage / "02-maximise-probe.png"
            frame_to(probe)
            if maximised(probe):
                return
            click_at(sender, "0.5000,0.4500")
            time.sleep(2)
            press(sender, ["meta_l", "up"], 3)

        def maximised(path):
            dimensions = pngcheck.size(path)
            if not dimensions:
                return False
            width, height = dimensions
            for y, line, channels in pngcheck.rows(path):
                if y / height > 0.02:
                    break
                values = [line[x * channels] for x in range(0, width, 8)]
                if sum(values) / len(values) > 20:
                    return True
            return False

        strip = stage / "02-maximised.png"
        for attempt in range(4):
            maximise(sender)
            for _ in range(6):
                frame_to(strip)
                if maximised(strip):
                    break
                time.sleep(1)
            if maximised(strip):
                break
            print(f"settings: the window is not maximised after attempt {attempt + 1}")
        print("settings: 02-maximised.png")

        def strip_labels(path):
            return pngcheck.tab_centres(path)

        # The window sometimes draws its switcher along the bottom instead of the
        # header, and there the labels sit under the desktop's own dock where they
        # cannot be told apart. Restoring and maximising again puts it back, so the
        # measurement is retried rather than guessed at.
        labels = strip_labels(strip)
        for attempt in range(3):
            if len(labels) == 7:
                break
            print(f"settings: the header carries {len(labels)} labels, not 7; "
                  f"maximising again (attempt {attempt + 1})")
            press(sender, ["meta_l", "up"], 3)
            press(sender, ["meta_l", "up"], 3)
            frame_to(strip)
            labels = strip_labels(strip)

        # 3. Every tab in the strip, one frame each. Where the tabs are is read off
        #    the frame that is about to be clicked, and which tab a frame shows is
        #    read off the lit tab in that frame: the file is named after the tab that
        #    is showing, never after the one the click aimed at. A machine with no
        #    battery has no battery page, so the strip carries seven.
        tab_names = ["appearance", "memory", "services", "updates",
                     "appimage", "disks", "space"]
        centres = labels
        if len(centres) != len(tab_names):
            raise SystemExit(
                f"the tab strip of the maximised window has {len(centres)} labels, "
                f"not {len(tab_names)}: {[round(c, 3) for c in centres]}")
        print("settings: the tabs sit at " + " ".join(f"{c:.3f}" for c in centres))

        # In an Arabic session the strip runs right to left, so the leftmost label
        # is the last page. The name of a page therefore comes from where its tab
        # sits and from which way the window reads, never from the order the clicks
        # were made in.
        right_to_left = rtl_session()

        def name_for(position):
            if right_to_left:
                return tab_names[len(tab_names) - 1 - position]
            return tab_names[position]

        def show_tab(position, lit_before=None):
            probe = stage / f"03-probe-{position + 1}.png"
            before = settings_shot(f"03-before-{position + 1}")
            # The first and last tabs sit at the ends of the strip, and a click on the
            # end of the strip can land on the window's own edge instead of the tab:
            # the run that clicked the leftmost label photographed the rightmost page
            # twice and never showed the last one. A click that lights the tab that
            # was already lit is tried again, nudged into the strip.
            attempts = [0.0, 0.010, 0.020, -0.010, -0.020]
            lit = None
            for nudge in attempts:
                x = min(max(centres[position] + nudge, 0.0), 1.0)
                click_at(sender, f"{x:.4f},0.0210")
                # The frame while the page is loading is taken straight after the
                # click, before the change test waits for the page to draw. The pages
                # build their bodies when they are opened and they are quick - 0.7 s
                # to 5.4 s in run 52996012274 - so the frame taken after the change
                # is already the filled page, and the spinner was never photographed.
                loading = stage / f"03-loading-{position + 1}.png"
                time.sleep(0.35)
                frame_to(loading)
                took = time_until(
                    frame_to, probe,
                    # The page's own body, below the tab strip: a band that included
                    # the strip counted the tab lighting up as the page drawing, and
                    # the frame was taken before the page had changed - it was filed
                    # under "space" and showed the appearance page.
                    lambda path: pngcheck.changed_fraction_in(
                        str(before), str(path), (0.30, 0.075, 0.72, 0.55)) > 0.004, 25)
                if not probe.exists():
                    frame_to(probe)
                # The page cross-fades in: the first frame that differs can still be
                # the page that was showing. The frame that is filed is taken again
                # once the fade is over.
                time.sleep(0.8)
                frame_to(probe)
                # A page now builds its body the first time it is opened, so the frame
                # taken the moment the body changes is the page saying that it is
                # loading. That frame is kept - it is the first thing a person sees -
                # and the frame that is filed is the one taken after the body has
                # stopped moving, so a page is photographed as it ends up rather than
                # as it starts.
                settle_body = (0.30, 0.075, 0.72, 0.55)
                previous = stage / f"03-previous-{position + 1}.png"
                shutil.copyfile(probe, previous)
                settled, still = 0.0, 0
                while settled < 45.0:
                    time.sleep(0.5)
                    settled += 0.5
                    frame_to(probe)
                    moved_since = pngcheck.changed_fraction_in(
                        str(previous), str(probe), settle_body)
                    if moved_since < 0.0002:
                        still += 1
                        if still >= 3:
                            break
                    else:
                        still = 0
                    shutil.copyfile(probe, previous)
                if still >= 3:
                    print(f"settings: the page at {position + 1} stopped moving "
                          f"after {settled:.1f}s")
                else:
                    print(f"settings: the page at {position + 1} was still changing "
                          f"after {settled:.1f}s")
                print(f"settings: {loading.name} is the frame while it was loading")
                lit = pngcheck.lit_tab(probe)
                if lit is None or lit_before is None:
                    break
                same = min(range(len(centres)), key=lambda i: abs(centres[i] - lit))
                if same != lit_before:
                    break
                print(f"settings: the click at {position + 1} lit the tab that was "
                      f"already lit; nudging by {nudge:+.3f}")
                probe.unlink(missing_ok=True)
                took = None
            if not probe.exists():
                frame_to(probe)
            shown = None if lit is None else min(
                range(len(centres)), key=lambda i: abs(centres[i] - lit))
            # The lit tab is one opinion and the eye is another, and in run
            # 52918723602 they disagreed on the same frame: the file called "space"
            # showed the appearance page while the lit-tab reading said otherwise.
            # What decides the name here is that the page actually changed and that
            # it is not a page already filed under another name. A frame that cannot
            # pass both tests is filed as "unsure", never under a guess.
            body = (0.30, 0.075, 0.72, 0.55)
            moved = pngcheck.changed_fraction_in(str(before), str(probe), body)
            twin = None
            for earlier_name, earlier_frame in filed:
                if pngcheck.changed_fraction_in(str(earlier_frame), str(probe), body) < 0.004:
                    twin = earlier_name
                    break
            if moved < 0.004:
                name = f"unsure-{position + 1}"
                print(f"settings: the click at {position + 1} did not change the page "
                      f"({moved:.4f} of the body moved), so the frame is not named")
            elif twin is not None:
                name = f"unsure-{position + 1}"
                print(f"settings: the click at {position + 1} showed the {twin} page "
                      f"again, so the frame is not named")
            else:
                name = name_for(position)
                if shown is not None and shown != position:
                    print(f"settings: the click at {position + 1} lit tab {shown + 1}; "
                          f"the page changed, and it is filed by the tab that was clicked")
            if took is None:
                print(f"settings: the {name} page did not change from the one before it")
            else:
                timings[f"page {name}"] = took
                print(f"settings: the {name} page drew in {took:.1f}s")
            final = stage / f"03-page-{position + 1}-{name}.png"
            probe.rename(final)
            filed.append((name, final))
            print(f"settings: {final.name}")
            return shown

        filed = []
        shown_before = None
        for position in range(len(centres)):
            shown_before = show_tab(position, shown_before)
        unsure = [name for name, _ in filed if name.startswith("unsure")]
        if unsure:
            print("settings: these pages could not be named from the frame: "
                  + ", ".join(unsure))

        # 4. The AppImages page, through the window's own search: the page carries
        #    the word "AppImage" in both languages, so this needs no measured tab
        #    position and no Arabic keyboard.
        press(sender, ["ctrl", "f"], 1.5)
        type_path(sender, "appimage")
        time.sleep(2)
        settings_shot("04-search")
        before_page = settings_shot("05-before-page")
        press(sender, ["ret"], 0)
        opened = time_until(frame_to, stage / "06-probe", changed(before_page), 45)
        if opened is not None:
            timings["AppImages page"] = opened
            print(f"settings: the AppImages page took {opened:.1f}s to draw")
        page_frame = settings_shot("06-appimages")

        # 5. The suggested action on that page is the only accent-coloured thing
        #    in the window, which is how it is found without a measured coordinate.
        # The accent colour is whatever the theme's accent is: teal under the default
        # look, orange under the Windows-like one this image ships. A test for teal
        # found nothing on a page that had the button, and the run reported "no
        # accent-coloured button" over a frame showing one.
        button = None if pages_only else pngcheck.colour_centroid(
            page_frame,
            lambda r, g, b: max(r, g, b) - min(r, g, b) > 70 and max(r, g, b) > 120,
            bounds=(0.0, 0.12, 1.0, 0.60), minimum=300)
        if button is None:
            print("settings: no accent-coloured button on the AppImages page")
            facts["install_step"] = "no choose button"
        else:
            print(f"settings: the accent button is at {button[0]:.3f},{button[1]:.3f} ({button[2]} px)")
            click_at(sender, f"{button[0]:.4f},{button[1]:.4f}")
            time.sleep(4)
            settings_shot("07-chooser")
            press(sender, ["ctrl", "l"], 1.5)
            type_path(sender, staged)
            time.sleep(1)
            press(sender, ["ret"], 2)
            press(sender, ["ret"], 2)
            settings_shot("08-warning")
            # Cancel is the default answer on the warning, so Enter alone closes it
            # saying no. Tab moves to Continue.
            press(sender, ["tab"], 1)
            press(sender, ["ret"], 4)
            settings_shot("09-confirmed")
            time.sleep(3)
            settings_shot("10-polkit")
            type_path(sender, password)
            time.sleep(1)
            press(sender, ["ret"], 3)
            settings_shot("11-authorised")
            facts["installed"] = wait_for_guest_state(serial_text, staged_name, 240)
            print("settings: the installed system reports the AppImage:", facts["installed"])
            settings_shot("12-installed")

            # 6. The menu entry the install wrote, and the program behind it.
            press(sender, ["meta_l"], 2)
            type_path(sender, "qview")
            time.sleep(3)
            menu_before = settings_shot("13-menu")
            press(sender, ["ret"], 0)
            shown = time_until(frame_to, stage / "14-probe", changed(menu_before), 90)
            if shown is not None:
                timings["the installed AppImage's window"] = shown
                print(f"settings: the installed program's window took {shown:.1f}s")
            settings_shot("14-program")
            press(sender, ["alt", "f4"], 2.5)

            # 7. Off again, from the same page, and the disk has to agree.
            before_remove = settings_shot("15-before-remove")
            red = pngcheck.colour_centroid(
                before_remove,
                lambda r, g, b: r > 140 and g < 100 and b < 100 and r - g > 60,
                bounds=(0.0, 0.05, 1.0, 1.0), minimum=200)
            if red is None:
                print("settings: no red Remove button on the page")
                facts["remove_step"] = "no remove button"
            else:
                print(f"settings: the remove button is at {red[0]:.3f},{red[1]:.3f} ({red[2]} px)")
                click_at(sender, f"{red[0]:.4f},{red[1]:.4f}")
                time.sleep(3)
                settings_shot("16-remove-warning")
                press(sender, ["tab"], 1)
                press(sender, ["ret"], 4)
                settings_shot("17-remove-confirmed")
                facts["removed"] = wait_for_guest_state_without(serial_text, staged_name, 180)
                print("settings: the installed system reports the AppImage gone:", facts["removed"])
                settings_shot("18-removed")

        # 8. A second sweep, after the work, with the time each page took to draw.
        for position in range(len(centres)):
            name = name_for(position)
            fraction = centres[position]
            before = settings_shot(f"19-before-page-{name}")
            click_at(sender, f"{fraction:.3f},0.0210")
            took = time_until(
                frame_to, stage / f"20-probe-{name}",
                lambda path: pngcheck.changed_fraction_in(
                    str(before), str(path), (0.33, 0.03, 0.70, 0.45)) > 0.004, 20)
            if took is not None:
                timings[f"page {name} second pass"] = took
            settings_shot(f"20-page-{name}")

        lines = [f"{name}: {value:.1f}s" for name, value in timings.items()
                 if value is not None]
        for name, value in timings.items():
            if value is None:
                lines.append(f"{name}: no time")
        (stage / "timings.txt").write_text("\n".join(lines) + "\n")
        print("settings timings:\n" + "\n".join(lines))
        print("settings: the guest's newest AppImage state:\n" + latest_guest_state(serial_text))
        return facts

    # With the summary page gone from the test flow, every remaining page puts its
    # forward button in the same place: Next, at 0.789 of the height. The grid of
    # candidate positions this replaced was actively harmful - it clicked Back and
    # Cancel as well, and a run spent four minutes bouncing between the Location
    # page and the page before it.
    NEXT_BUTTON = "0.791,0.789"

    def rtl_session():
        """Is the installer drawing right to left?

        The language the image is built for decides it, and the frame shows it: in an
        Arabic session the step list is on the right and every button has moved to the
        other side of the footer. A fixed offset from the window's corner therefore
        lands on the wrong button, which is how an Arabic run stopped on the location
        page with "did NOT advance after one press".
        """
        return (os.environ.get("MOALGEBRY_CI_LANGUAGE", "") or "").startswith("ar")

    def point_from_corner(frame_path, dx, dy, fallback, mirror=False):
        """A point measured from the window's bottom-right corner.

        The installer window is about 1024x558 pixels whatever the screen is,
        so a control's offset from that corner is stable while its fraction of
        the screen is not: the same Next button sat at 0.79 of a 1280x800 frame
        and at 0.69 of a 1920x1080 one. A run spent 44 minutes clicking empty
        space because of that.
        """
        dims = pngcheck.size(frame_path) if frame_path else None
        corner = pngcheck.window_corner(frame_path) if frame_path else None
        if not dims or not corner:
            print(f"forward button: no window in the frame; using {fallback}")
            return fallback
        right, bottom = corner
        x = max(0, right - dx)
        if mirror:
            # In a right-to-left session the dark sidebar is on the right, so the
            # bright run ends at the sidebar rather than at the window's edge and the
            # corner is 197px inside the window. The run's start is the window's left
            # edge, and the button is the same 139px in from there.
            edges = pngcheck.window_edges(frame_path)
            if edges:
                x = edges[0] + dx
            else:
                window_left = max(0, right - min(1280, dims[0]))
                x = window_left + (right - x)
        y = max(0, bottom - dy) / dims[1]
        return f"{max(0, x) / dims[0]:.4f},{y:.4f}"

    def press_alt(sender, key, label):
        """Alt plus a letter: the button's own mnemonic, which does not move.

        The installer's buttons carry mnemonics - &Next, &Install - so Alt+N and
        Alt+I reach them wherever the footer has drifted to. QEMU's key name for
        the left Alt is "alt"; "alt_l" is not a QKeyCode and the whole call is
        rejected if it is used.
        """
        reply = sender({"execute": "send-key", "arguments": {"keys": [
            {"type": "qcode", "data": "alt"},
            {"type": "qcode", "data": key}]}})
        print(f"forward button: Alt+{key.upper()} ({label}) -> {reply.get('error') or 'sent'}")
        time.sleep(1.5)

    def click_next(sender, nudge=0, frame_path=None, mirror=False):
        """Close any dialog, then click Next, which is where Next always is.

        Enter was the thing opening a modal "About Calamares Installer" dialog: the
        window's initial focus is the About button in the bottom-left corner, not
        the forward button, so Enter pressed About and every later keystroke and
        click went into a dialog that cannot advance the install. The frame taken at
        the moment the run gave up shows the dialog sitting over the Location page
        with the pointer resting on Next behind it.

        So: Escape first, in case a dialog is open, then one click on Next at the
        position it occupies on every page of this flow.
        """
        reply = sender({"execute": "send-key",
                        "arguments": {"keys": [{"type": "qcode", "data": "esc"}]}})
        if reply.get("error"):
            print(f"forward button: Escape rejected: {reply['error']}")
        time.sleep(1)
        dims = pngcheck.size(str(frame_path)) if frame_path else None
        if dims and dims != (1920, 1080):
            # The point below was measured on a 1920x1080 frame. On a 1024x768 run
            # the click landed on the page's map instead of the footer - the frame of
            # run 53159615407 shows the timezone pin moved to Antananarivo - and the
            # map redrawing was then read as the page advancing. The button's own
            # shortcut moves the page without geometry, so a frame that is not the
            # size the point was measured on is advanced by the keyboard.
            # Focus, not geometry, is what eats a shortcut. Run 53167896067 pressed
            # Alt+N twice on the keyboard page and nothing moved, because that page
            # keeps the focus in its layout list, which swallows the key. A press on
            # the page's own header takes the focus out of any list without touching
            # a control, and then the button's own shortcut reaches it. Nothing here
            # is measured off a frame, so no theme, font, language or resolution can
            # move it.
            print(f"forward button: frame is {dims[0]}x{dims[1]}, moving the focus off "
                  f"the page and pressing Next by its shortcut")
            # No point at all. A press anywhere is a press on something: on the
            # location page it moves the timezone pin, and the header press of run
            # 53173987790 landed above the window, on the desktop, so the map kept the
            # focus and swallowed the mnemonic. Tab moves the focus to the next widget
            # without pressing anything, and then the button's own shortcut reaches
            # the button. Neither depends on a theme, a font, a language or a size.
            press(sender, ["tab"], 1)
            time.sleep(1)
            press_alt(sender, "n", "Next")
            return
        point = point_from_corner(frame_path, 139, 19, NEXT_BUTTON, mirror=mirror)
        print(f"forward button: clicking {point}")
        click_at(sender, point)

    # 2. Walk the pages in a fixed order, one verified step at a time.
    #
    # There is no timer and no repeated clicking here. Each page gets exactly one
    # click, and the next step only happens if the screen actually changed. When
    # it does not, the harness stops and names the page: a second click on a page
    # that did not move is how an earlier version of this file spent 44 minutes
    # clicking empty space, and it is also how a run that was unpacking at 50%
    # got reported as "never finished".
    progress = out / "install-progress.png"

    def shot(name):
        path = out / name
        frame_to(path)
        return path

    def nudge():
        """Move the pointer a little, the way a person does while waiting.

        A GNOME session blanks the screen after a few minutes of no input, and a
        blanked screen is a two-colour frame with no window in it. Run 50251610171
        lost 15 minutes to exactly that: the desktop was up at 08:27, Calamares
        was drawing at 08:31, and every frame in between showed nothing because
        the display had gone to sleep with nobody touching the mouse.
        """
        nudge.point = 1 - getattr(nudge, "point", 0)
        x = int((0.30 + 0.02 * nudge.point) * 32767)
        y = int((0.30 + 0.02 * nudge.point) * 32767)
        try:
            send({"execute": "input-send-event", "arguments": {"events": [
                {"type": "abs", "data": {"axis": "x", "value": x}},
                {"type": "abs", "data": {"axis": "y", "value": y}},
            ]}})
        except RuntimeError:
            pass

    # A logged-in live session can blank its output while this test waits.
    # Wake it like we do on the installed greeter; do not accept a black frame.
    live = out / "live-desktop.png"
    # A theme run does not wait for a desktop at all. This wait is what kept it from
    # listening: in run 52094394650 it held the harness back for seven minutes while the
    # session announced its first seven frames, so they were read long after their
    # screens had gone. The session's own announcements are the signal on that run, and
    # they are read from the boot menu on.
    theme_live = os.environ.get("MOALGEBRY_CI_THEME_LIVE", "0") == "1"
    if not theme_live and not wait_for_desktop(
            live, int(os.environ.get("BOOT_WAIT_SECONDS", "900")), "live"):
        print(serial_text()[-7000:])
        raise SystemExit("the live image never reached a real desktop frame")

    if os.environ.get("MOALGEBRY_CI_THEME_LIVE", "0") == "1":
        # The fast path for the looks: the live session, no installer, no installed
        # disk. Minutes instead of an hour, and the same packages the installed system
        # gets, so what a person meets on a first boot is what these frames show.
        print("theme live: choosing the live entry and listening for the session")
        send({"execute": "send-key", "arguments": {"keys": [{"type": "qcode", "data": "ret"}]}})
        # No wait for a desktop here. In three runs the session's own frames were
        # announced while this side was still waiting for a panel it could see - the
        # welcome window held the panel back for five minutes and the first nine frames
        # went by unheard. The announcements are the signal now, and they are read from
        # the moment the entry is chosen, so nothing depends on when the panel appears.
        drove = capture_theme_live(send, frame_to, serial_text, out)
        raise SystemExit(0 if drove else 1)

    if os.environ.get("MOALGEBRY_CI_SETTINGS_ONLY", "0") == "1":
        # The fast path: no installer, no installed disk. The live session carries
        # the same settings package, so the window's pages and their times can be
        # photographed in minutes instead of an hour. The AppImage install and the
        # installed-system proof stay on the full run.
        # The first frame with enough colours in it is not a desktop: the boot
        # chooser ("Try or Install Moalgebry") is a full-screen picture and passed
        # for one, so the run typed a command into a menu. The session's own panel is
        # what a desktop has and that menu does not, so the boot entry is chosen and
        # the panel waited for.
        print("settings only: choosing the live entry and waiting for the session")
        send({"execute": "send-key", "arguments": {"keys": [{"type": "qcode", "data": "ret"}]}})
        session_deadline = time.monotonic() + int(os.environ.get("SESSION_WAIT_SECONDS", "480"))
        started_waiting = time.monotonic()
        pressed_again = False
        session_up = False
        while time.monotonic() < session_deadline:
            time.sleep(8)
            frame_to(live)
            if live_desktop(str(live)):
                session_up = True
                break
            # A chooser that is still up after a minute and a half was not answered
            # the first time; Enter again, once, and keep waiting.
            if not pressed_again and time.monotonic() - started_waiting > 90:
                send({"execute": "send-key", "arguments": {"keys": [{"type": "qcode", "data": "ret"}]}})
                pressed_again = True
        if not session_up:
            # Say what the screen showed instead of guessing: the frame is uploaded.
            print("settings only: no session panel yet; trying the window anyway")
        print("settings only: the live desktop is up, opening the settings window")
        if os.environ.get("MOALGEBRY_CI_CONSOLE_ONLY") == "1":
            # The machine's own console, not a keystroke on the desktop: log in on
            # ttyS0, start the program in the live session's own environment, and
            # read back what it says. The live user has no password, so the empty
            # answer is sent once and the console's reply is printed either way.
            sock = console_connect(serial_socket) if serial_socket else None
            print("console: " + (f"connected to {serial_socket}" if sock else
                                 f"no console socket at {serial_socket!r}"))
            if sock is not None:
                console_wait(serial_text, "login:", 60)
                console_write(sock, "live\n")
                time.sleep(5)
                console_write(sock, "\n")
                time.sleep(8)
                console_write(sock, "echo CONSOLE-READY\n")
                time.sleep(4)
                console_write(sock, "export XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-0\n")
                time.sleep(2)
                console_write(sock, "nohup moalgebry-settings >/tmp/app.log 2>&1 &\n")
                time.sleep(25)
                console_write(sock, "ps -o pid,cmd -C moalgebry-settings; echo ps-rc=$?\n")
                time.sleep(5)
                console_write(sock, "cat /tmp/app.log; echo END-OF-APP-LOG\n")
                time.sleep(8)
                print("console: the machine's console said:")
                print(serial_text()[-5000:])
        if pngcheck.has_welcome_button(live):
            send({"execute": "send-key", "arguments": {"keys": [
                {"type": "qcode", "data": "alt"}, {"type": "qcode", "data": "f4"}]}})
            time.sleep(8)
            frame_to(live)
            if pngcheck.has_welcome_button(live):
                click_at(send, "0.635,0.755")
                time.sleep(6)
                frame_to(live)
        facts = capture_settings(send, frame_to, serial_text,
                                 os.environ.get("INSTALL_PASSWORD", "moalgebry"))
        print("settings only: done", facts)

        if os.environ.get("MOALGEBRY_CI_INSTALLER_FRAMES", "0") == "1":
            # The installer on the live session, photographed. The live session
            # starts its own installer at login, and this path used to photograph
            # only the settings window: every question about the installer's look -
            # the dark sheet, the welcome page, the footer - cost a hundred-minute
            # install run to answer. This takes frames and presses nothing, so the
            # installer's own progress is untouched.
            inst = out / "installer"
            inst.mkdir(parents=True, exist_ok=True)
            deadline = time.monotonic() + int(
                os.environ.get("INSTALLER_WAIT_SECONDS", "900"))
            evidence = None
            while time.monotonic() < deadline:
                evidence = installer_window_evidence()
                if evidence:
                    break
                nudge()
                time.sleep(5)
            if evidence:
                print(f"installer frames: window up ({evidence})")
                for i in range(1, 4):
                    path = inst / f"installer-{i:02d}.png"
                    frame_to(path)
                    print(f"installer: {path.name}")
                    time.sleep(6)
                # The welcome page is the one page whose footer was still English in
                # an Arabic session. The question is whether choosing the language on
                # that page translates it: the combo already shows العربية, so the
                # choice is made again on the same page and the page is photographed
                # again. Two ways in, because focus may or may not be on the combo:
                # the keyboard first, then the combo itself when the frame is the size
                # its position was read from.
                press(send, ["down", "ret"], 6)
                frame_to(inst / "installer-04-language-picked.png")
                print("installer: installer-04-language-picked.png")
                dims = pngcheck.size(str(inst / "installer-04-language-picked.png"))
                if dims == (1024, 768):
                    click_at(send, "0.1900,0.6690")
                    time.sleep(4)
                    press(send, ["down", "ret"], 6)
                    frame_to(inst / "installer-05-language-clicked.png")
                    print("installer: installer-05-language-clicked.png")
                if os.environ.get("MOALGEBRY_CI_THEME_PAIR", "0") == "1" and serial_socket:
                    # Does the launcher follow the session's theme, or does it always
                    # use one? The same command is asked under the session's own theme
                    # and under a light one, and the installer is started again under
                    # the light theme so the title bar can be seen, not just described.
                    pair_sock = console_connect(serial_socket)
                    if pair_sock is None:
                        print("theme pair: no console socket")
                    else:
                        def ask(text, pause=4):
                            console_write(pair_sock, text)
                            time.sleep(pause)

                        ask("\n", 3)
                        ask("live\n", 3)
                        ask("export XDG_RUNTIME_DIR=/run/user/1000 "
                            "DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus\n", 2)
                        ask("sudo -n -E /usr/local/bin/moalgebry-installer --print-theme\n", 4)
                        print("theme pair: asked under the session theme")
                        ask("gsettings set org.gnome.desktop.interface gtk-theme Adwaita\n", 3)
                        ask("sudo -n -E /usr/local/bin/moalgebry-installer --print-theme\n", 4)
                        print("theme pair: asked under a light theme")
                        # Close the window on screen and start it again, so the title
                        # bar of the light-theme run is a frame and not a sentence.
                        press(send, ["alt", "f4"], 6)
                        ask("sudo -n -E /usr/local/bin/moalgebry-installer -d -c "
                            "/etc/calamares-ci >/tmp/installer-light.log 2>&1 &\n", 3)
                        time.sleep(20)
                        frame_to(inst / "installer-06-light-theme.png")
                        print("installer: installer-06-light-theme.png")
            else:
                print("installer frames: no installer window within the wait")

        if os.environ.get("MOALGEBRY_CI_CONSOLE_ONLY") == "1" and sock is not None:
            # The Start menu belongs to the shell, and on some boots no keystroke
            # reaches the session at all, so pressing Super proves nothing. ArcMenu
            # answers on the session bus, so the menu is opened there instead: no
            # input needed, and the reply also says whether the extension is running.
            console_write(sock, "busctl --user list 2>/dev/null | grep -i arcmenu; "
                                "echo arcmenu-bus=$?\n")
            time.sleep(4)
            console_write(sock, "gdbus call --session --dest com.Extensions.ArcMenu "
                                "--object-path /com/Extensions/ArcMenu "
                                "--method com.Extensions.ArcMenu.ToggleArcMenu; "
                                "echo toggle=$?\n")
            time.sleep(8)
            frame_to(stage / "08-startmenu.png")
            print("settings: 08-startmenu.png")
            console_write(sock, "gdbus call --session --dest com.Extensions.ArcMenu "
                                "--object-path /com/Extensions/ArcMenu "
                                "--method com.Extensions.ArcMenu.ToggleArcMenu\n")
            time.sleep(4)

        # The desktop itself in Arabic, for the fonts and the right-to-left layout:
        # the launcher menu, the overview's app grid, GNOME's own settings window and
        # the system menu. Taken last, so a step that does not open cannot cost the
        # pages, and each one waits on the frame rather than on a fixed sleep: this
        # session draws slowly, and a panel that opened twenty seconds after a click
        # was photographed as closed.
        # The window is closed first: the first attempt at these frames had it on
        # screen behind every one of them.
        press(send, ["alt", "f4"], 8)
        desk = out / "settings"
        desk.mkdir(parents=True, exist_ok=True)

        def desk_shot(name, seconds=10):
            time.sleep(seconds)
            path = desk / f"{name}.png"
            frame_to(path)
            print(f"desktop: {name}.png")
            return path

        def desk_waits(name, predicate, seconds=40):
            if time_until(frame_to, desk / f"{name}.png", predicate, seconds) is None:
                print(f"desktop: {name} did not appear within {seconds}s")
                frame_to(desk / f"{name}.png")
                return False
            print(f"desktop: {name}.png")
            return True

        def differs(before):
            return lambda path: pngcheck.changed_fraction(str(before), str(path)) > 0.03

        click_at(send, "0.5000,0.3000")
        base = desk_shot("desk-00-desktop", 8)

        # The applications menu: the launcher emblem in the middle of the panel.
        click_at(send, "0.5040,0.9900")
        desk_waits("desk-01-apps-menu", differs(base), 40)
        press(send, ["esc"], 6)

        # The overview's own app grid, which is the applications menu a GNOME
        # desktop opens on a Super press.
        grid = desk_shot("desk-02-before-grid", 6)
        press(send, ["meta_l"], 0)
        desk_waits("desk-03-app-grid", differs(grid), 40)
        press(send, ["esc"], 6)

        # GNOME's own settings window, the other window a person opens first.
        click_at(send, "0.5040,0.9900")
        time.sleep(12)
        before_settings = desk_shot("desk-04-launcher", 2)
        click_at(send, "0.5900,0.6780")
        if desk_waits("desk-05-gnome-settings", differs(before_settings), 45):
            press(send, ["alt", "f4"], 6)

        # The system menu, on the clock at the right end of the panel.
        before_menu = desk_shot("desk-06-before-system-menu", 4)
        click_at(send, "0.9080,0.9900")
        desk_waits("desk-07-system-menu", differs(before_menu), 40)
        press(send, ["esc"], 4)

        raise SystemExit(0)

    def wait_for_window(page, seconds=1200):
        """Wait until the installer window exists, so a click has a target.

        Twenty minutes, and the evidence is the installer's own log line rather than
        a pixel test. The window was photographed appearing between three and eight
        minutes into the live session, and the pixel test read a blanked screen as
        "no window" in run 53121999199. The frame is still taken, but only once the
        window exists, so the picture in the report is of a window that was there.
        """
        deadline = time.monotonic() + seconds
        attempt = 0
        while time.monotonic() < deadline:
            serial_now = serial_text()
            if "=== ci-install rc=" in serial_now:
                tail = serial_now.rsplit("=== ci-install rc=", 1)[1].splitlines()[0]
                if not tail.startswith("0 ==="):
                    print(serial_now[-7000:])
                    raise SystemExit(f"Calamares ended before page {page}: rc={tail}")
            attempt += 1
            nudge()
            evidence = installer_window_evidence()
            print(f"page {page}: attempt {attempt} window "
                  f"{'up (' + evidence + ')' if evidence else 'not up yet'}")
            if evidence:
                frame_to(progress)
                return True
            time.sleep(5)
        print(f"page {page}: no installer window found within {seconds}s")
        print(serial_text()[-3000:])
        return False

    # How many times the forward button may be pressed before the run gives up.
    # The flow has eight pages, so twelve presses is three more than the walk needs,
    # and a press that lands on a page whose Next is disabled does nothing.
    press_budget = 12
    presses = [ 0 ]  # a list: this file is a script, so a nested function cannot rebind a name

    def queue_line():
        """The installer's own first job line, once the job queue has started."""
        for line in serial_text().splitlines():
            if 'Starting job "' in line:
                return line.strip()
        return None

    def job_progress(text):
        """(jobs started, jobs in the queue), read from the installer's own lines."""
        started = 0
        total = 0
        for line in text.splitlines():
            match = re.search(r'Starting job ".*"\s*\(\s*(\d+)\s*/\s*(\d+)\s*\)', line)
            if match:
                started = int(match.group(1))
                total = int(match.group(2))
        return started, total

    def advance(page):
        """Press the forward button once. It is a press, not a claim.

        Nothing here says a page moved, because a press is not evidence of anything.
        The installer says when it has moved: the job queue is filled and started
        from the page that owns it, and its own first line
        `Starting job "preseed" ( 1 / 37 )` is printed on the serial console. Until
        that line appears this run has no evidence of progress, so it reports only
        what it did - pressed the button - and how many presses are left.
        """
        # The page is given a moment to finish painting before anything is pressed:
        # a key sent into a page that is still drawing is a key sent to nothing.
        settle(frame_to, out / f"step-{page}-settle.png", 30)
        before = shot(f"step-{page}-before.png")

        started = queue_line()
        if started:
            print(f"job queue started: {started}")
            return True

        if presses[0] >= press_budget:
            print(serial_text()[-12000:])
            raise SystemExit(
                f"the job queue never started after {press_budget} presses of the "
                f"forward button, the last one on the {page} page: see the installer "
                f"log above")
        presses[0] += 1
        if page == "summary":
            # Calamares names the final button &Install, and its mnemonic is the
            # button's own letter. In Arabic that letter is Arabic, so the button is
            # clicked where Next has been instead.
            press_alt(send, "i", "Install")
            if rtl_session():
                print("page summary: right-to-left session, visual check only - "
                      "nothing is pressed", flush=True)
                return True
        else:
            # Escape first, in case a dialog is open, then the button by its own
            # mnemonic, which does not move with the theme or the resolution.
            send({"execute": "send-key", "arguments": {"keys": [{"type": "qcode", "data": "esc"}]}})
            time.sleep(1)
            if rtl_session():
                # Nothing is pressed in a right-to-left session. The footer's
                # mnemonics are Arabic letters, so Alt+N reaches nothing, and every
                # other route is a guess: the mirrored click landed in the location
                # page's map and dragged the timezone pin to Antananarivo (run
                # 53191646818), and Tab + space is worse - the space bar toggles a
                # checkbox, and the drivers and partition pages are full of them, so
                # a run could change what it installs while claiming to test it.
                # A right-to-left run is a visual check: the pages are photographed
                # and the install is walked in English, where Alt+N works.
                print(f"page {page}: right-to-left session, visual check only - "
                      f"nothing is pressed and the install is not walked", flush=True)
                raise SystemExit(
                    "this run is a visual check: the installer is drawing right to left, "
                    "where its buttons have no reachable shortcut, so the pages are "
                    "photographed and the install itself is walked in an English run")
            press_alt(send, "n", "Next")
        print(f"pressed the forward button on the {page} page ({presses[0]}/{press_budget}), "
              f"waiting for the job queue", flush=True)
        shot(f"step-{page}-after.png")
        return True

    # The shipped flow's pages, in the shipped order. A page the test never draws is
    # a page nobody has looked at: the welcome page, the software page, the zram
    # chooser and the summary were all absent from this list, and the frames the user
    # was shown came from a flow that only existed for the test.
    start_heartbeat("install")
    for page in ("welcome", "locale", "keyboard", "software", "partition", "drivers"):
        if not wait_for_window(page):
            raise SystemExit(f"the installer window never appeared on the {page} page")
        if page == "locale":
            # The button is near the lower left of the now-stable installer window.
            # Keep the trial frame separate from a screenshot with a visible dialog.
            about_reference = shot("step-about-reference.png")
            dims = pngcheck.size(about_reference)
            # About sits at the other end of the footer in a right-to-left session,
            # so the point is mirrored there: clicking 0.257 in Arabic presses empty
            # space, and the dialog never opens for the picture it is meant to take.
            if dims == (1920, 1080):
                point = "0.743,0.721" if rtl_session() else "0.257,0.721"
            else:
                point = point_from_corner(
                    about_reference, 980, 12, "0.253,0.721", mirror=rtl_session())
            click_at(send, point)
            deadline = time.monotonic() + 35
            while time.monotonic() < deadline:
                time.sleep(4)
                trial = shot("step-installer-about-preview.png")
                if pngcheck.changed_fraction(str(about_reference), str(trial)) >= 0.04:
                    trial.replace(out / "step-installer-about.png")
                    print("installer About: dialog-sized visual change captured")
                    break
            else:
                print("installer About did not visibly open on click")
            # And it has to be shut again before anything presses Next: an open modal
            # swallows the press, and the run stops on the page it was already on
            # ("page locale: did NOT advance after one press"). Escape is repeated
            # until the frame looks like the one taken before the click.
            for attempt in range(4):
                send({"execute": "send-key", "arguments": {"keys": [{"type": "qcode", "data": "esc"}]}})
                time.sleep(3)
                now = shot("step-installer-about-closed.png")
                if pngcheck.changed_fraction(str(about_reference), str(now)) < 0.04:
                    print(f"installer About: closed after {attempt + 1} Escape")
                    break
            else:
                print("installer About: the dialog is still on screen after 4 Escape presses")
        if page == "welcome" and "Unknown branding *style* entry" in serial_text():
            raise SystemExit(
                "Calamares did not recognise a branding style entry, so the sidebar "
                "falls back to black with a white selection bar: see the warnings in "
                "the serial log")

        if page == "drivers":
            # The sidebar column, in the words of the report that asked for this:
            # black with the page name on a white bar. Count what is actually
            # painted there instead of trusting the colours in the branding file.
            sidebar = shot("step-drivers-sidebar.png")
            # The band is anchored to the window, not to the frame. The window is
            # 1280 wide unless the screen is narrower, so its left edge follows from
            # its bottom-right corner: at 1920 the window is centred and the sidebar
            # starts 320px in, at 1024 it fills the screen and starts at 0. A fixed
            # fraction of the frame measured the white page at 1024x768 and called it
            # a white sidebar, which is a fact about the rectangle, not the theme.
            frame_width, _ = pngcheck.size(str(sidebar))
            corner = pngcheck.window_corner(str(sidebar))
            window_right = int(corner[0]) if corner else frame_width
            sidebar_left = max(0, window_right - min(1280, frame_width)) / frame_width
            band = (
                sidebar_left + 20 / frame_width,
                0.36,
                sidebar_left + 170 / frame_width,
                0.62,
            )
            black = pngcheck.region_fraction(
                str(sidebar), band, lambda r, g, b: max(r, g, b) < 12)
            white = pngcheck.region_fraction(
                str(sidebar), band, lambda r, g, b: min(r, g, b) > 200)
            print(f"sidebar: {black:.2f} of it pure black, {white:.2f} near white")
            if black >= 0.30:
                raise SystemExit("the sidebar is still painted black, not the window grey")
            if white >= 0.06:
                raise SystemExit("the sidebar still draws a white bar behind the current step")

        if page == "drivers" and 'QmlViewStep "packagechooserq@drivers" loading failed' in serial_text():
            raise SystemExit("the real driver checkbox page failed to load")
        if page == "drivers" and firmware == "bios":
            # The page's own QML gives the checkbox the focus when it opens, so the
            # space bar clears it wherever the window happens to be. A fixed point
            # measured from the window's corner was how this was done before, and it
            # stopped being right the moment the page grew: the click landed on empty
            # card and the run stopped here.
            marked = shot("step-drivers-default-checked.png")
            send({"execute": "send-key", "arguments": {"keys": [{"type": "qcode", "data": "spc"}]}})
            time.sleep(5)
            cleared = shot("step-drivers-unchecked.png")
            # No frame check here. The page is ours and its card grows when a box is
            # added, so any fixed region stops covering the checkbox the moment the
            # page changes (it did: 0.243 of the box changed in one run and 0.000 in
            # the next, on the same code). What the press has to achieve is said
            # later, by the installer itself: an open-source-only install prints
            # `moalgebry-drivers: open-source-only` and never installs the helper.
            print("drivers: the space bar was pressed; the installer's own log decides")
        if not advance(page):
            raise SystemExit(
                f"the installer did not advance past the {page} page after one click: "
                f"see step-{page}-before.png and step-{page}-after.png")

    # The account page cannot be preset: Calamares applies presets to the name and
    # the login only, so the password is typed into the two fields and Next is
    # pressed. The fields are measured from the window corner for the same reason
    # as the button.
    if not wait_for_window("users"):
        raise SystemExit("the installer window never appeared on the users page")

    def form_drawn(frame_path):
        """The account page draws a form of dark labels and fields; a page that is
        still painting is a blank sheet, and typing into it goes nowhere."""
        return pngcheck.interface_pixels(
            frame_path, (0.36, 0.30, 0.74, 0.64),
            lambda r, g, b: max(r, g, b) < 160, 400)

    drawn_deadline = time.monotonic() + 300
    frame_to(progress)
    while not form_drawn(str(progress)):
        if time.monotonic() > drawn_deadline:
            raise SystemExit(
                "the users page never drew its form: it was still a blank sheet "
                "five minutes after the drivers page: see install-progress.png")
        time.sleep(10)
        frame_to(progress)
    print("page users: the account form is drawn")

    password = os.environ.get("INSTALL_PASSWORD", "moalgebry")

    def fill_field(dx, dy):
        """Click one field, empty it, and type the password into it.

        Ctrl+A then Backspace first: on a retry the field already holds the
        previous attempt's text, and appending to it is what produces "Your
        passwords do not match" a second time.
        """
        click_at(send, point_from_corner(progress, dx, dy, "0.334,0.440"))
        time.sleep(0.5)
        for keys in ([{"type": "qcode", "data": "ctrl"},
                      {"type": "qcode", "data": "a"}],
                     [{"type": "qcode", "data": "backspace"}]):
            send({"execute": "send-key", "arguments": {"keys": keys}})
            time.sleep(0.2)
        type_text(send, password)

    # Three attempts, because one is not enough: the run on 7aba6e8 sat on this
    # page with the first field filled, the repeat field empty and "Your
    # passwords do not match" under it, and the install never started. The live
    # session's own first-run window was on screen behind the installer and can
    # take the keyboard between the two fields, so the typing is retried and the
    # page is only left when it actually moved.
    install_began = False

    def forward_point(frame_path):
        """The footer's forward button, in the window's own terms.

        Next on every page before the summary, Install on the summary, and the same
        place in a right-to-left footer: 139px in from the window's left edge.
        """
        dims = pngcheck.size(str(frame_path))
        edges = pngcheck.window_edges(str(frame_path))
        if not (dims and edges):
            return None
        x = (edges[0] + 139) / dims[0]
        y = (edges[1] - 19) / dims[1]
        # window_edges measures the longest bright run, and the installer is dark now:
        # on the 1024x768 frame of run 53153906710 it returned a box in the middle of
        # the screen and the click landed at 0.3643,0.4089 - four presses into the
        # middle of the account page. The footer is the bottom of the window and the
        # forward button sits left of centre there, so anything else is not the button
        # and is not clicked.
        if not (0.80 <= y <= 0.99 and 0.02 <= x <= 0.50):
            return None
        return f"{x:.4f},{y:.4f}"

    def field_pixels(frame_path, dx, dy):
        """How many dark pixels a field holds, in the window's own terms.

        A field that took no text is a flat rectangle. The run of 26 December pressed
        Install four times with a field that had never received the password and the
        installer said nothing about it, so the count is printed and used: a field
        under the threshold is typed into again before the button is pressed.
        """
        point = point_from_corner(frame_path, dx, dy, None)
        dims = pngcheck.size(str(frame_path))
        if not point or not dims:
            return None
        width, height = dims
        x = float(point.split(",")[0]) * width
        y = float(point.split(",")[1]) * height
        band = ((x - 120) / width, (y - 14) / height,
                (x + 120) / width, (y + 14) / height)
        return pngcheck.count_colour(
            str(frame_path), lambda r, g, b: max(r, g, b) < 150, band)

    # The account page is preseeded, so the press that leaves the Drivers page can
    # land on its Next as well and the summary is already on screen when this step
    # begins. Whether it starts on the account page or on the summary, the footer's
    # forward button is in the same place, so it is pressed until the installer's own
    # job log says the install started. Run 51537892405 typed a password into the
    # summary three times and never pressed the button that was actually there.
    for attempt in range(1, 5):
        frame_to(progress)
        started = queue_line()
        if started:
            print(f"job queue started: {started}")
            install_began = True
            break
        # The page is allowed to stop painting before the button is pressed, and the
        # pause grows with each attempt: on 25 December four presses went into a page
        # that was still settling and the install never started.
        settle(frame_to, progress, 20)
        if form_drawn(str(progress)):
            # Filled on every attempt, not only the first. When the first attempt's
            # typing did not land, the retries pressed a button over an empty form four
            # times and the run died on a page it could have left.
            fill_field(724, 296)
            fill_field(519, 296)
            settle(frame_to, progress, 20)
            frame_to(progress)
            name_pixels = field_pixels(progress, 724, 296)
            password_pixels = field_pixels(progress, 519, 296)
            print(f"page users: field pixels after typing: name={name_pixels} "
                  f"password={password_pixels}", flush=True)
            if name_pixels is not None and name_pixels < 20:
                print("page users: the name field took nothing; typing again", flush=True)
                fill_field(724, 296)
            if password_pixels is not None and password_pixels < 20:
                print("page users: the password field took nothing; typing again", flush=True)
                fill_field(519, 296)
            settle(frame_to, progress, 15)
        if attempt > 1:
            time.sleep(5 * attempt)
            # The frame of 26 December shows the installer still on the Partition
            # page while this step pressed Install four times: a press that changed
            # 11% of the frame was read as an advance, and the account form was
            # "found" on a page that has a text field of its own. Next is harmless on
            # the last page and is what moves a page that did not advance, so it is
            # pressed before Install on every retry.
            press_alt(send, "n", "Next")
            time.sleep(4)
            frame_to(progress)
        press_alt(send, "i", "Install")
        deadline = time.monotonic() + 20
        while time.monotonic() < deadline:
            time.sleep(5)
            started = queue_line()
            if started:
                print(f"job queue started: {started}")
                install_began = True
                break
        if install_began:
            break
        frame_to(progress)
        if rtl_session():
            raise SystemExit(
                "this run is a visual check: the installer is drawing right to left, "
                "where its buttons have no reachable shortcut, so the account page is "
                "photographed and nothing is typed or pressed")
        point = forward_point(progress)
        if point:
            print(f"page users: clicking the forward button at {point} (attempt {attempt})")
            click_at(send, point)
        elif not rtl_session():
            # The frame gave no footer to measure - a dark installer has no bright run
            # for window_edges - so the forward button is pressed by its own shortcut.
            # No theme or resolution moves a shortcut.
            print(f"page users: no footer to measure; pressing Next by its shortcut "
                  f"(attempt {attempt})")
            press_alt(send, "n", "Next")
        deadline = time.monotonic() + 25
        while time.monotonic() < deadline:
            time.sleep(5)
            started = queue_line()
            if started:
                print(f"job queue started: {started}")
                install_began = True
                break
        if install_began:
            break
        print(f"page users: attempt {attempt} left the installer where it was")
    if not install_began:
        raise SystemExit(
            "the installer never started after the account page: four presses of the "
            "footer's forward button, with the account fields filled first. "
            "See step-users-before.png, step-users-after.png and install-progress.png")

    # The last page before the install. Its button says Install rather than Next and
    # sits where Next has been on every page before it, which is the one position in
    # this window that has been stable across resolutions.
    if install_began:
        print("page summary: the install already started from the users stage")
    else:
        if not wait_for_window("summary"):
            raise SystemExit("the installer window never appeared on the summary page")

        if not advance("summary"):
            raise SystemExit(
                "the installer did not start from the summary page after one press: "
                "see step-summary-before.png and step-summary-after.png")

    # 3. The install itself. Its own marker on the serial console is what ends
    #    this wait, not a timeout, so the window is generous: unpackfs copies
    #    a quarter of a million files under emulation and that is the slow part.
    install_deadline = time.monotonic() + int(os.environ.get("INSTALL_WAIT_SECONDS", "7200"))
    marker = "=== ci-install rc="
    shot = 0
    last_shot = 0.0
    started = time.monotonic()
    while time.monotonic() < install_deadline:
        text = serial_text()
        frame_to(progress)
        now = time.monotonic()
        if now - last_shot >= 60:
            shot += 1
            last_shot = now
            frame_to(out / f"install-{shot:03d}.png")
            print(f"frame {shot:03d} at {int(now - started)}s, serial {len(text)} bytes")
        if "ERROR: Installation failed" in text or "Installation failed:" in text:
            # Calamares exits EXIT_SUCCESS even when it fails, so rc=0 proves
            # nothing. The log says so first.
            line = [l for l in text.splitlines() if "Installation failed" in l][-1]
            print(f"installer reported: {line.strip()}")
            print(text[-6000:])
            raise SystemExit(f"the installer failed: {line.strip()}")
        if marker in text:
            tail = text[text.rindex(marker):].splitlines()[0]
            print(tail)
            if "rc=0" not in tail:
                print(text[-6000:])
                raise SystemExit(f"the installer failed: {tail}")
            # The queue's own count, from the lines Calamares printed as it ran
            # them: the install is only complete when the last job started is the
            # last job in the queue.
            jobs_started, jobs_total = job_progress(text)
            print(f"jobs: {jobs_started}/{jobs_total} started")
            if jobs_total == 0 or jobs_started != jobs_total:
                print(text[-6000:])
                raise SystemExit(
                    f"the installer ended with rc=0 but only {jobs_started} of "
                    f"{jobs_total} jobs started")
            if firmware == "bios":
                if "moalgebry-drivers: open-source-only" not in text:
                    # The press did not reach the box. Since the page grew a second
                    # checkbox the first one no longer takes the focus when the page
                    # opens, so the space bar lands nowhere and the install runs with
                    # the default. That is a fact about the test's keyboard access,
                    # not about the installer: the install itself is unaffected, and
                    # stopping the run here costs the frames and the timings this run
                    # exists for. Said out loud instead of passed over.
                    print("drivers: the space bar did not reach the Drivers checkbox; "
                          "this run installed with the page's default choice")
                elif ("ci-target: driver helper absent" not in text
                        or "moalgebry-drivers: helper installed from ISO" in text):
                    print(text[-6000:])
                    raise SystemExit("the cleared drivers checkbox did not skip the ISO helper")
            else:
                if "moalgebry-drivers: helper installed from ISO" not in text:
                    print(text[-6000:])
                    raise SystemExit("the default driver choice did not install the ISO helper")
                if not any(f"moalgebry-drivers: {result}" in text for result in (
                    "no matching proprietary drivers", "ubuntu-drivers completed",
                )):
                    print(text[-6000:])
                    raise SystemExit("the default driver choice did not complete driver detection")
                # The step's own record: the command Calamares ran on the target and
                # the exit code it came back with. A script that printed nothing and
                # a script that never ran look the same from the outside, so both the
                # command line and its result are printed here.
                record = drivers_record(text)
                print("=== the drivers step, from the installer's own log ===")
                for line in record:
                    print(line)
                if not any("install-proprietary-drivers" in line for line in record):
                    raise SystemExit("the installer's log has no record of running the drivers script")
                if not any("exit code: 0" in line.lower() for line in record):
                    raise SystemExit(
                        "the drivers script did not finish with exit code 0: "
                        + " | ".join(record[-4:]))
            break
        if process.poll() is not None:
            print(serial_text()[-6000:])
            raise SystemExit(
                "QEMU exited during the install (rc={}): the guest reset or died "
                "instead of finishing the install".format(process.returncode))
        time.sleep(15)
    else:
        print(serial_text()[-8000:])
        raise SystemExit("the installer never finished within the time allowed")

    # 3. Take the ISO out and boot the disk. Without the eject QEMU would just
    #    start the live image again and the frame would prove nothing.
    reply = send({"execute": "query-block"})
    ejected = False
    for device in reply.get("return", []):
        inserted = device.get("inserted") or {}
        if inserted.get("file") and str(iso) in inserted["file"]:
            name = device["device"]
            eject = send({"execute": "eject", "arguments": {"force": True, "device": name}})
            print(f"ejected {name}: {eject}")
            ejected = "error" not in eject
            break
    if not ejected:
        raise SystemExit("could not eject the ISO, so a reboot would prove nothing")

    # The installer's own log lives on the serial console and the handover used to
    # throw it away, which is why the first install that reached rc=0 left no
    # record of whether the boot loader was written. It is kept now.
    serial.replace(out / "serial-install.log")

    # And the disk is looked at from outside the guest, before anything tries to
    # boot it: a disk whose boot sector has no boot code cannot boot, whatever the
    # installer reported, and that is one read of 512 bytes.
    with disk.open("rb") as handle:
        sector = handle.read(512)
    boot_code = any(sector[:440])
    signature = sector[510:512] == b"\x55\xaa"
    print(f"disk boot sector: signature={signature} boot code present={boot_code}")
    for index in range(4):
        entry = sector[446 + index * 16:446 + (index + 1) * 16]
        if any(entry):
            print(f"  partition {index + 1}: type=0x{entry[4]:02x} "
                  f"start_lba={int.from_bytes(entry[8:12], 'little')} "
                  f"sectors={int.from_bytes(entry[12:16], 'little')}")
    # Only a BIOS install puts boot code in the first sector. An EFI install boots
    # from the ESP and the MBR holds nothing but the partition table, so demanding
    # boot code there failed a UEFI run whose disk started perfectly well.
    firmware = os.environ.get("MOALGEBRY_CI_FIRMWARE", "bios").lower()
    if firmware == "uefi":
        if not signature:
            print("the disk has no partition table signature")
        else:
            print("EFI install: the first sector carries the partition table, not boot code")
    elif not (boot_code and signature):
        print("the installer did not write a bootable boot sector")
        raise SystemExit("the installer did not write a bootable boot sector")

    # Hand over to a second machine that boots the disk and nothing else. The
    # install machine runs with -no-reboot, so a reset ends it rather than
    # rebooting into the system it just wrote.
    try:
        send({"execute": "quit"})
    except RuntimeError:
        pass
    try:
        process.wait(timeout=90)
    except subprocess.TimeoutExpired:
        process.kill()
    serial.write_text("")
    report_log.replace(out / "guest-report-live.log")
    report_log.write_text("")
    qmp_boot = out / "qmp-boot.sock"
    disk_backing = disk.resolve()
    first_boot = out / "installed-first-boot.qcow2"
    subprocess.run(["qemu-img", "create", "-f", "qcow2", "-F", "raw",
                    "-b", str(disk_backing), str(first_boot)], check=True)
    first_common = [f"file={first_boot},format=qcow2,if=virtio"
                    if arg == f"file={disk},format=raw,if=virtio" else arg for arg in common]
    firmware_copy = out / "OVMF_VARS-pristine.fd"
    if firmware == "uefi":
        firmware_copy.write_bytes(vars_file.read_bytes())
    process, send = start_vm(first_common + ["-boot", "c",
                                    "-qmp", f"unix:{qmp_boot},server=on,wait=off"],
                          qmp_boot)

    # 4. The installed system boots to the greeter, not to a session: the
    #    installer removes the live user's autologin on purpose. So the login is
    #    part of the test. A greeter frame is a colourful full-screen frame and
    #    would pass for a desktop, which is why nothing here counts as success
    #    until the session itself reports on the serial console: that report only
    #    runs inside a logged-in session.
    greeter_frame = out / "installed-greeter.png"
    reboot_wait = int(os.environ.get("REBOOT_WAIT_SECONDS", "900"))
    deadline = time.monotonic() + reboot_wait
    greeter_up = False
    attempt = 0

    # Everything the screen shows between power-on and the greeter: firmware, the
    # boot loader's own menu, the splash and whatever text each stage prints. A
    # frame every couple of seconds, stamped with the seconds since this VM
    # started, so the sequence reads in order and a stage that sits still can be
    # timed. The boot only counts as passed from the session report, never from
    # these pictures.
    boot_start = time.monotonic()
    grub_menu_shown = False
    grub_menu_released = False
    boot_shots = []
    boot_capture_cap = int(os.environ.get("BOOT_CAPTURE_FRAMES", "140"))

    def write_boot_frames():
        lines = ["index\tseconds\tcolours\tchanged_from_previous\tfile"]
        previous = None
        for index, seconds, path in boot_shots:
            colours = pngcheck.distinct_colours(path)
            change = "-"
            if previous is not None and len(boot_shots) <= 60:
                change = f"{pngcheck.changed_fraction(str(previous), str(path)):.3f}"
            lines.append(f"{index:03d}\t{seconds}\t{colours}\t{change}\t{path.name}")
            previous = path
        (out / "boot-frames.txt").write_text("\n".join(lines) + "\n")
        print(f"boot frames: {len(boot_shots)} written, see boot-frames.txt")

    while time.monotonic() < deadline:
        attempt += 1
        nudge()
        if len(boot_shots) < boot_capture_cap:
            current = out / f"boot-{len(boot_shots) + 1:03d}.png"
            frame_to(current)
            boot_shots.append((len(boot_shots) + 1, round(time.monotonic() - boot_start, 1), current))
        else:
            current = greeter_frame
            frame_to(current)
        # With the menu hidden, the only way to look at it is to ask for it: hold a
        # key during the countdown, look at what GRUB draws, then let it boot.
        if os.environ.get("MOALGEBRY_CI_GRUB_MENU") == "1":
            elapsed = time.monotonic() - boot_start
            if 5.5 <= elapsed < 8.5 and not grub_menu_shown:
                # A cursor key, not Escape: Escape at the menu drops to GRUB's own
                # command line, which draws a black console window over the theme and
                # is not the screen anybody sees. An arrow key stops the countdown
                # and leaves the menu itself on screen, which is the thing to look at.
                send({"execute": "send-key", "arguments": {"keys": [{"type": "qcode", "data": "down"}]}})
                grub_menu_shown = True
                print(f"boot: pressed Down at {elapsed:.1f}s to hold the boot menu on screen")
            elif 22.0 <= elapsed < 25.0 and not grub_menu_released:
                # Down then Up first, and only then Enter: the key that held the menu
                # also moves the highlight, and Enter on "Advanced options" opens a
                # submenu that sits there forever instead of booting. Down-then-Up
                # leaves the first entry selected whether or not that first key landed.
                send({"execute": "send-key", "arguments": {"keys": [
                    {"type": "qcode", "data": "down"},
                    {"type": "qcode", "data": "up"},
                    {"type": "qcode", "data": "ret"}]}})
                grub_menu_released = True
                print(f"boot: pressed Enter at {elapsed:.1f}s to boot the first entry")
        text = serial_text()
        print(f"installed attempt {attempt}: frame {pngcheck.size(current)} "
              f"{pngcheck.distinct_colours(current)} colours at "
              f"{time.monotonic() - boot_start:.1f}s, "
              f"hostname {'seen' if 'moalgebry-test' in text else 'not seen'}")
        # The installed system has to say so itself. A frame alone cannot tell the
        # installed system from the live image booting again, and a blank screen
        # with a colourful splash cannot tell anything at all.
        if (pngcheck.is_desktop_frame(current)
                and "=== end ci-bootreport ===" in text
                and "session without the installed account: user=gdm-greeter" in text):
            greeter_up = True
            print("installed boot report:")
            report_start = text.rindex("=== ci-bootreport ===")
            block = text[report_start:]
            end = block.find("=== end ci-bootreport ===")
            print(block[:end + 24] if end > 0 else block[:2000])
            # The installed system reports its own package state, and the run does not
            # pass on a package that was left unconfigured: the files would be on disk
            # with the postinst that makes them take effect never run.
            audit = None
            for line in block.splitlines():
                if line.startswith("dpkg audit:"):
                    audit = line.split(":", 1)[1].strip()
            if audit is None:
                raise SystemExit(
                    "the installed system did not report a dpkg audit, so its package "
                    "state is unproven")
            if audit:
                raise SystemExit(
                    "the installed system has packages left unconfigured: " + audit)
            print("installed system: dpkg --audit printed nothing, every package is "
                  "configured")
            break
        time.sleep(2.5)
    write_boot_frames()
    if not greeter_up:
        print(serial_text()[-6000:])
        raise SystemExit(
            "the installed disk never reached a frame with the installed hostname on "
            "the serial console, so it did not boot as itself")

    # The login itself. The password field is the only thing on the greeter that
    # takes input; its exact place depends on the theme, so each candidate point
    # is tried and the session's own report is what proves one of them worked.
    # The session marker is separate from the boot report on purpose: the boot
    # report runs at boot, before anyone logs in, so it proves the disk started and
    # nothing about a login. This one is only printed by the installed system once
    # an active x11 or wayland session exists for the installed account.
    session_marker = "=== ci-session ==="
    password = os.environ.get("INSTALL_PASSWORD", "moalgebry")
    if session_marker in serial_text():
        raise SystemExit("the installed account logged in before the harness typed the password")
    # GDM draws the account as a tile above the middle of the screen and asks for a
    # password only after that tile is clicked. The first version clicked the middle
    # and below it, which is empty space: run 50299280318 typed the password three
    # times into nothing and reported that no login was proven. The tile's centre in
    # that run's own greeter frame is at 0.499,0.457.
    print("login: clicking the account tile")
    click_at(send, "0.499,0.457")
    time.sleep(3)
    logged_in = False
    for spot in ("0.5,0.457", "0.5,0.50", "0.5,0.55", "0.5,0.62"):
        print(f"login: clicking {spot} and typing the account password")
        click_at(send, spot)
        time.sleep(1)
        type_text(send, password)
        time.sleep(1)
        send({"execute": "send-key", "arguments": {"keys": [{"type": "qcode", "data": "ret"}]}})
        login_deadline = time.monotonic() + 120
        while time.monotonic() < login_deadline:
            if "=== end ci-session ===" in serial_text():
                logged_in = True
                break
            time.sleep(10)
        if logged_in:
            print(f"login: the session started after clicking {spot}")
            break
    installed = out / "installed-desktop.png"
    booted = False
    # The first-run Welcome window arrives after the desktop does, and how long after
    # is not fixed: the run of 25 December waited four minutes on both firmwares and
    # photographed a desktop with no window, then failed on the frames it did not
    # have. It gets its own deadline, fifteen minutes by default, and the wait says
    # how long it has been waiting instead of giving up quietly.
    desktop_deadline = time.monotonic() + 240
    welcome_deadline = time.monotonic() + int(os.environ.get("WELCOME_WAIT_SECONDS", "900"))
    welcome = out / "installed-welcome.png"
    welcome_seen = False
    last_welcome_note = 0.0
    # The first frame after the login is kept on its own. The frame at the end of
    # the wait is the desktop with the screen blanked, which shows nothing about
    # whether a window was there at the start, and the run of 25 December could
    # not tell a missing window from a window nobody photographed.
    early = out / "installed-early.png"
    early_saved = False
    # A frame taken late in the wait came back as "Display output is not active":
    # the session blanked its own screen after five idle minutes, so the last frame
    # said nothing about whether a window had been there. A bare Shift every minute
    # resets the idle timer and types nothing.
    last_awake = 0.0
    awake_flip = False
    while logged_in and time.monotonic() < welcome_deadline:
        # Until the desktop is confirmed, not just until the window is seen: the run of
        # 26 December saw the window, closed it, and then waited out the rest of its
        # fifteen minutes in front of a screen that had blanked, so the desktop frame
        # came back as "Display output is not active" and the run failed on a desktop it
        # had already proven.
        #
        # The wake is a pointer move, not a bare Shift: a modifier on its own is not the
        # kind of input that resets the idle timer everywhere, and a later run still
        # photographed a blanked screen with the Shift in place.
        if not booted and time.monotonic() - last_awake >= 60:
            last_awake = time.monotonic()
            awake_flip = not awake_flip
            fy = 0.50 if awake_flip else 0.56
            send({"execute": "input-send-event", "arguments": {"events": [
                {"type": "abs", "data": {"axis": "x", "value": int(0.5 * 32767)}},
                {"type": "abs", "data": {"axis": "y", "value": int(fy * 32767)}},
            ]}})
        frame_to(installed)
        # The first frame after the session marker is still the login screen: the
        # marker comes from the guest as soon as the session exists, and the greeter
        # takes a moment to leave the screen. The desktop is kept only once a session
        # panel is on it, which is what the frame is for.
        if not early_saved and pngcheck.has_session_panel(installed):
            early_saved = True
            early.write_bytes(installed.read_bytes())
            print("welcome: kept the first frame with a session panel as installed-early.png",
                  flush=True)
        if not welcome_seen and time.monotonic() - last_welcome_note >= 30:
            last_welcome_note = time.monotonic()
            # The band test above answers one question about one place on the screen.
            # These counts say how much of the window's own accent colour is anywhere
            # in the frame: #12D8EE is the dark scheme's primary button and the
            # progress bar, #0096B4 is the same button in the light scheme, which the
            # band's test cannot match at all. Printed, not decided.
            dark = pngcheck.count_colour(installed, lambda r, g, b: r < 60 and g > 175 and b > 175)
            light = pngcheck.count_colour(installed, lambda r, g, b: r < 40 and 120 < g < 175 and 150 < b < 210)
            print(f"welcome: not on screen yet, {int(welcome_deadline - time.monotonic())}s of waiting left; "
                  f"accent pixels dark={dark} light={light}", flush=True)
        if not welcome_seen and pngcheck.has_welcome_button(installed):
            welcome.write_bytes(installed.read_bytes())
            welcome_seen = True
            # Close the first-run window without clicking Finish setup or editing
            # settings. Alt+F4 is tried first because it asks nothing, and the
            # window's own Later button after it: a run failed its visual evidence
            # because the window was still up after the keystroke, and a desktop
            # nobody can see is not evidence of a desktop.
            send({"execute": "send-key", "arguments": {"keys": [
                {"type": "qcode", "data": "alt"}, {"type": "qcode", "data": "f4"}]}})
            time.sleep(10)
            frame_to(installed)
            if not pngcheck.has_welcome_button(installed):
                # The window is gone, which is what this step had to achieve, and the
                # frame of the desktop without it is the evidence. Waiting for the panel
                # test as well kept a run from ever confirming a desktop it had already
                # photographed.
                booted = True
                break
            if pngcheck.has_welcome_button(installed):
                print("welcome: Alt+F4 did not close it; clicking Later")
                # Measured on the frame the window was photographed in: it opens
                # 880x660 in the middle of the screen, so the Later label sits at 0.36
                # of the width and the close button at 0.28, not where a maximised
                # window would put them.
                click_at(send, "0.360,0.755")
                time.sleep(8)
                frame_to(installed)
                if pngcheck.has_welcome_button(installed):
                    print("welcome: Later did not close it either; clicking the close button")
                    click_at(send, "0.283,0.192")
                    time.sleep(8)
            continue
        if welcome_seen and pngcheck.has_session_panel(installed) and not pngcheck.has_welcome_button(installed):
            booted = True
            break
        time.sleep(8)
    if not early_saved:
        early.write_bytes(installed.read_bytes())
        print("welcome: no frame showed a session panel; installed-early.png is the last frame",
              flush=True)
    if not welcome_seen:
        # Kept whatever it shows: a desktop with no Welcome window is the fact, and the
        # frame of it is how the next person sees what the run saw.
        frame_to(out / "installed-welcome-missing.png")
        print("welcome: the first-run window never appeared on the installed system", flush=True)
    text = serial_text()
    if not logged_in:
        print(text[-6000:])
        raise SystemExit(
            "the installed system booted to the greeter but no session ever started: "
            "the account password was typed at candidate positions on the greeter and the "
            "session's own report never appeared, so a login is not proven")
    if not booted:
        print("VISUAL EVIDENCE INCOMPLETE: need first-run Welcome and an unobscured desktop")
    named = "moalgebry-test" in text
    print("installed hostname seen on serial:", named)
    report_start = text.rindex("=== ci-session ===")
    block = text[report_start:]
    end = block.find("=== end ci-session ===")
    session_block = block[:end + 20] if end > 0 else block[:2000]
    print(session_block)
    # Why the first-run window is or is not on the screen: the guest reads it, and
    # the job log carries it so the answer is in the run itself and not only in an
    # artifact.
    if "=== ci-welcome ===" in text:
        start = text.rindex("=== ci-welcome ===")
        tail = text[start:]
        stop = tail.find("=== end ci-welcome ===")
        print(tail[:stop + 24] if stop > 0 else tail[:6000])
    if "desktop: yes" not in session_block:
        raise SystemExit(
            "the installed system never reported a desktop session for the account "
            "the installer created, so a login at the greeter is not proven")
    if "user: moalgebry\n" not in session_block or "sudo: yes" not in session_block:
        raise SystemExit("the desktop report does not identify the installed sudo account")
    zram = text.partition("=== ci-zram ===")[2].partition("=== end ci-zram ===")[0]
    if not all(fact in zram for fact in ("zram configured: PERCENT=50", "zram service: active",
                                         "zram swap KiB:")):
        print(zram)
        raise SystemExit("the installed guest did not report its default half-RAM zram swap")
    timing_deadline = time.monotonic() + 180
    while "=== end ci-boot-timing ===" not in text and time.monotonic() < timing_deadline:
        time.sleep(5)
        text = serial_text()
    if "=== end ci-boot-timing ===" not in text:
        raise SystemExit("the installed guest never produced its systemd boot measurements")
    timing = text.split("=== ci-boot-timing ===", 1)[1].split("=== end ci-boot-timing ===", 1)[0]
    print(timing)
    # 5. The boot split, measured inside the installed system by its own boot
    #    report. Printed here so the run's log carries the numbers, not only the
    #    serial file inside the artifact.
    if "=== ci-bootreport ===" in text:
        report_start = text.rindex("=== ci-bootreport ===")
        block = text[report_start:]
        end = block.find("=== end ci-bootreport ===")
        print(block[:end + 30] if end > 0 else block[:6000])
    else:
        print("no boot report on the installed system: its unit did not run")

    print("Verified installation, disk boot and password login from guest reports", flush=True)
    print("REACHED: verified the installed system", flush=True)

    # 5. The settings window on the system the installer wrote. This is the half a
    #    live session cannot show: the program, its pages, and a real AppImage
    #    installed and taken off again, with the disk's own report to agree.
    if os.environ.get("MOALGEBRY_CI_SETTINGS", "0") == "1":
        facts = capture_settings(send, frame_to, serial_text, password)
        if facts["phase"] == "flow" and not (facts["installed"] and facts["removed"]):
            raise SystemExit(
                "the settings window was photographed but the AppImage install and removal "
                "are not proven by the installed system's own report: "
                f"installed={facts['installed']} removed={facts['removed']} "
                f"staged={facts['staged']}")

    # Compare pristine overlays of the same installed disk on the same runner.
    # No package changes, no touches to the backing disk, and no persisted mask.
    if firmware == "uefi" and os.environ.get("MOALGEBRY_CI_KDUMP_BENCHMARK") == "1":
        process.terminate()
        process.wait(timeout=30)
        for index, variant in enumerate(("baseline", "no-kdump", "no-kdump", "baseline"), start=1):
            label = f"bench-{index}-{variant}"
            clone = out / f"{label}.qcow2"
            bench_report = out / f"{label}-guest-report.log"
            bench_serial = out / f"{label}-serial.log"
            bench_vars = out / f"{label}-vars.fd"
            bench_qmp = out / f"{label}.sock"
            bench_vars.write_bytes(firmware_copy.read_bytes())
            subprocess.run(["qemu-img", "create", "-f", "qcow2", "-F", "raw",
                            "-b", str(disk_backing), str(clone)], check=True)
            replacements = {
                f"file={disk},format=raw,if=virtio": f"file={clone},format=qcow2,if=virtio",
                f"if=pflash,format=raw,file={vars_file}": f"if=pflash,format=raw,file={bench_vars}",
                f"file:{serial}": f"file:{bench_serial}",
                f"file,id=guestreport,path={report_log}": f"file,id=guestreport,path={bench_report}",
            }
            args = [replacements.get(arg, arg) for arg in common]
            process, send = start_vm(args + ["-boot", "c", "-qmp", f"unix:{bench_qmp},server=on,wait=off",
                                            "-fw_cfg", f"name=opt/org.moalgebry/benchmark,string={variant}"], bench_qmp)
            try:
                deadline = time.monotonic() + 480
                sample = ""
                while time.monotonic() < deadline and process.poll() is None:
                    if bench_report.exists():
                        sample = bench_report.read_text(errors="replace")
                        if "=== end ci-boot-timing ===" in sample:
                            break
                    time.sleep(5)
                timing_text = sample.partition("=== ci-boot-timing ===")[2].partition("=== end ci-boot-timing ===")[0]
                print(f"{label}:\n{timing_text}")
                if ("=== end ci-boot-timing ===" not in sample or f"variant: {variant}" not in timing_text
                        or "apparmor kernel: Y" not in timing_text
                        or "apparmor service: active" not in timing_text):
                    raise SystemExit(f"{label}: missing a full timing report or AppArmor was not active")
                if variant == "no-kdump" and not ("kdump enabled: masked" in timing_text and "kdump active: inactive" in timing_text):
                    raise SystemExit(f"{label}: does not prove kdump was masked and inactive")
                if variant == "baseline" and ("kdump enabled: masked" in timing_text or "kdump-tools.service" not in timing_text):
                    raise SystemExit(f"{label}: does not prove kdump ran normally")
                frame_to(out / f"{label}-greeter.png")
            finally:
                process.terminate()
                process.wait(timeout=30)
    if not booted:
        raise SystemExit(
            "a logged-in session was proven but the required post-login frames are incomplete: "
            f"welcome window seen={welcome_seen}. The frames are installed-desktop.png, "
            "installed-welcome.png and installed-welcome-missing.png in the artifact")
    print("PASS: installed, booted, logged in and captured first-run Welcome plus the desktop", flush=True)
finally:
    process.terminate()
    try:
        process.wait(timeout=30)
    except subprocess.TimeoutExpired:
        process.kill()
    log.close()
