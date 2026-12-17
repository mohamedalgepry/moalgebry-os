"""Install the built ISO onto a disposable disk and prove the result boots.

The point of this test is the whole path a person takes: boot the live image,
run the installer, let it write the disk, then boot that disk and see a desktop.
Nothing here is allowed to pass on a frame that is really a boot console, and the
installed boot is only accepted when the serial console shows the installed
system's own hostname, which the live image never uses.
"""
import json
import os
import socket
import subprocess
import sys
import time
from pathlib import Path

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
serial.write_text("")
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
    "-vga", "std",
    "-display", "none",
    "-serial", "file:" + str(serial),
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
    """Type lower-case text and spaces into the focused field."""
    keys = []
    for char in text:
        if char == " ":
            keys.append({"type": "qcode", "data": "spc"})
        elif char.isalpha():
            keys.append({"type": "qcode", "data": char.lower()})
        elif char == "-":
            keys.append({"type": "qcode", "data": "minus"})
    for key in keys:
        sender({"execute": "send-key", "arguments": {"keys": [key]}})
        time.sleep(0.05)

def start(args, socket_path):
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


process, send = start(cmd, qmp)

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
        return serial.read_text(errors="replace")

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

    # The installer's footer moves with the page and with how tall the summary is,
    # and it has now moved twice: once when the button became Install, once when
    # the guided layout added a swap partition and the summary grew. Guessing a
    # single coordinate has cost two whole runs, so the forward button is searched
    # for across a small grid of positions instead, one per nudge, until the log
    # shows a job starting. The far right is left out on purpose: Cancel lives
    # there.
    FORWARD_CANDIDATES = (
        "0.791,0.825", "0.791,0.845", "0.791,0.805",
        "0.755,0.825", "0.830,0.825", "0.791,0.865",
        "0.755,0.845", "0.830,0.845",
    )

    def press_alt(sender, key, label):
        """Alt plus a letter: the button's own mnemonic, which does not move.

        The installer's buttons carry mnemonics - &Next, &Install - so Alt+N and
        Alt+I reach them wherever the footer has drifted to. This is the way to
        press a button that cannot be found by its coordinates.
        """
        reply = sender({"execute": "send-key", "arguments": {"keys": [
            # QEMU's key name for the left Alt is "alt"; "alt_l" is not a QKeyCode
            # and the whole send-key was rejected, which looked like the mnemonic
            # doing nothing rather than never being sent.
            {"type": "qcode", "data": "alt"},
            {"type": "qcode", "data": key}]}})
        print(f"forward button: Alt+{key.upper()} ({label}) -> {reply.get('error') or 'sent'}")
        time.sleep(1.5)

    def click_next(sender, nudge=0):
        """Start the install, by mnemonic first and by position second.

        The footer moves with the page and with how tall the summary is, and two
        runs were lost to one guessed coordinate. Alt+I is the Install button's
        own accelerator and Alt+N the Next button's, so they land wherever the
        button is; the coordinate is kept only as a last resort.
        """
        # Enter first: on every page of this flow the forward button is the
        # default action, so Enter is the cheapest way to press it and needs no
        # coordinate, no mnemonic and no knowledge of the layout.
        reply = sender({"execute": "send-key",
                        "arguments": {"keys": [{"type": "qcode", "data": "ret"}]}})
        print(f"forward button: Enter -> {reply.get('error') or 'sent'}")
        time.sleep(2)
        press_alt(sender, "i", "Install")
        press_alt(sender, "n", "Next")
        spot = FORWARD_CANDIDATES[nudge % len(FORWARD_CANDIDATES)]
        print(f"forward button: also clicking {spot}")
        click_at(sender, spot)

    # 1. The live desktop has to come up before the installer can be trusted to.
    live = out / "live-desktop.png"
    if not wait_for_desktop(live, int(os.environ.get("BOOT_WAIT_SECONDS", "300")), "live"):
        raise SystemExit("the live image never reached a real desktop frame")

    # 2. The unattended install runs from the live session and reports on the
    #    serial console. Waiting on its own marker is what makes this a test of
    #    the installer rather than a test of a sleep.
    install_deadline = time.monotonic() + int(os.environ.get("INSTALL_WAIT_SECONDS", "2700"))
    marker = "=== ci-install rc="
    progress = out / "install-progress.png"
    last_length = -1
    last_change = time.monotonic()
    nudges = 0
    shot = 0
    last_shot = 0.0
    started = time.monotonic()
    while time.monotonic() < install_deadline:
        text = serial_text()
        # A screen during the install says what the log cannot: whether the
        # installer is working or sitting on a page waiting for a click. The
        # frames are kept as a numbered series, not just the newest, so the page
        # before and after each Enter can be compared instead of remembered.
        frame_to(progress)
        now = time.monotonic()
        if now - last_shot >= 60:
            shot += 1
            last_shot = now
            frame_to(out / f"install-{shot:03d}.png")
            print(f"frame {shot:03d} at {int(now - started)}s, serial {len(text)} bytes")
        if len(text) != last_length:
            last_length = len(text)
            last_change = time.monotonic()
        # The installer's pages are walked with Enter: every question already has
        # its answer in the module configuration, so Enter accepts each one and
        # lands on Install. On the progress page the key does nothing, which is
        # why it is sent on a timer rather than once.
        elif time.monotonic() - last_change > 25 and nudges < 80:
            # Five minutes with nothing new on the console. If a page is waiting
            # for a person, one Enter moves it on and the log says so; if jobs are
            # running, the key lands on the progress page and changes nothing.
            nudges += 1
            shot += 1
            if nudges <= 10:
                frame_to(out / f"nudge-{nudges}-before.png")
            # The pages before the account one all have their answers in the
            # module configuration, so Enter walks them. The account page cannot
            # be preset: Calamares applies presets to the name and the login only,
            # so the password is typed into the two fields and then Next is
            # pressed. Everything is done through the emulated keyboard and
            # tablet, which is also how a person does it.
            if nudges <= 3:
                send({"execute": "send-key",
                      "arguments": {"keys": [{"type": "qcode", "data": "ret"}]}})
                click_next(send, nudges)
                print(f"no serial output for 25s; sent Enter and a click on Next "
                      f"(nudge {nudges})")
            else:
                for field in ("0.334,0.440", "0.494,0.440"):
                    click_at(send, field)
                    time.sleep(0.5)
                    type_text(send, os.environ.get("INSTALL_PASSWORD", "moalgebry"))
                click_next(send, nudges)
                print(f"no serial output for 25s; typed the account password and "
                      f"clicked Next (nudge {nudges})")
            time.sleep(20)
            if nudges <= 10:
                frame_to(out / f"nudge-{nudges}-after.png")
            print(f"nudge {nudges}: serial now {len(serial_text())} bytes")
            last_change = time.monotonic()
        if "ERROR: Installation failed" in text or "Installation failed:" in text:
            # Calamares exits EXIT_SUCCESS even when it fails, so rc=0 proves
            # nothing. The log says so first, and saying it here stops the run
            # waiting out the whole install window for a process that has already
            # given up.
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
    if not (boot_code and signature):
        print("the installer did not write a bootable boot sector")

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
    qmp_boot = out / "qmp-boot.sock"
    process, send = start(common + ["-boot", "c",
                                    "-qmp", f"unix:{qmp_boot},server=on,wait=off"],
                          qmp_boot)

    # 4. The installed system has to boot on its own and show a desktop. Its
    #    hostname is the preseeded one, which the live image never uses, so the
    #    serial console is proof of which system answered.
    installed = out / "installed-desktop.png"
    booted = wait_for_desktop(installed, int(os.environ.get("REBOOT_WAIT_SECONDS", "900")), "installed")
    text = serial_text()
    named = "moalgebry-test" in text
    print("installed hostname seen on serial:", named)
    if not booted:
        print(text[-6000:])
        raise SystemExit("the installed system never reached a real desktop frame")
    if not named:
        print(text[-6000:])
        raise SystemExit(
            "a desktop appeared after the reboot but the serial console never showed "
            "the installed hostname, so this may be the live image again"
        )
    # 5. The boot split, measured inside the installed system by its own boot
    #    report. Printed here so the run's log carries the numbers, not only the
    #    serial file inside the artifact.
    if "=== ci-bootreport ===" in text:
        start = text.rindex("=== ci-bootreport ===")
        block = text[start:]
        end = block.find("=== end ci-bootreport ===")
        print(block[:end + 30] if end > 0 else block[:6000])
    else:
        print("no boot report on the installed system: its unit did not run")

    print("PASS: installed, rebooted from the disk, and reached a desktop")
finally:
    process.terminate()
    try:
        process.wait(timeout=30)
    except subprocess.TimeoutExpired:
        process.kill()
    log.close()
