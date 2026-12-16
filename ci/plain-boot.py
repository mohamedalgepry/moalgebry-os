"""Boot the built ISO in QEMU and take one frame of what appears.

A frame is only accepted when it is wide enough to be a desktop, has more than a
handful of colours, and the live session has said so on the serial console. The
colour check is done here rather than with an external tool so it cannot quietly
disappear on a runner that lacks one: a black screen has passed this test before.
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
if os.environ.get("MOALGEBRY_CI_SHOWCASE") == "1":
    (out / "showcase").write_text("1")
disk = out / "disk.img"
with disk.open("wb") as handle:
    handle.truncate(20 * 1024 * 1024 * 1024)

qmp = out / "qmp.sock"
frame = out / "live-desktop.png"
serial = out / "serial.log"
log = (out / "qemu.log").open("wb")
cmd = [
    "qemu-system-x86_64", "-machine", "q35", "-accel", "tcg,thread=multi",
    "-m", "4096", "-smp", "2", "-nodefaults",
    "-drive", f"file={disk},format=raw,if=virtio",
    "-cdrom", str(iso),
    "-boot", "d",
]
# A desktop is judged at the size a person actually uses. virtio-gpu takes the
# size from QEMU, where the plain VGA adapter only offers what its BIOS has.
resolution = os.environ.get("MOALGEBRY_CI_RESOLUTION", "").strip()
if resolution:
    width, height = resolution.lower().split("x")
    # virtio-vga rather than virtio-gpu-pci: it keeps a VGA-compatible mode when
    # the guest has no virtio-gpu driver, so a missing module costs resolution
    # instead of the whole desktop.
    cmd += ["-device", f"virtio-vga,xres={width},yres={height}"]
else:
    cmd += ["-vga", "std"]
cmd += [
    # User-mode networking: a store with no network shows nothing, and the
    # point of photographing it is to see whether all three sources appear.
    "-nic", "user,model=virtio-net-pci",
    "-display", "none",
    "-qmp", f"unix:{qmp},server=on,wait=off",
    "-serial", "file:" + str(serial),
    # -nodefaults also removes the PS/2 keyboard and mouse, so every key this
    # harness sent went nowhere: the install pages never advanced and the lock
    # screen only ever woke by chance. virtio input devices give send-key and
    # absolute pointer events somewhere to land.
    "-device", "virtio-keyboard-pci", "-device", "virtio-tablet-pci",
]
def click_at(sender, fractions):
    """Move the pointer, then press, as two separate events.

    Sent as one batch, the motion and the press were coalesced and only the motion
    landed: the pointer hovered (the last frame shows a Files tooltip under it) and
    nothing was ever clicked. A short gap between the two gives the guest a chance to
    process the move before the button goes down.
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

process = subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT)
try:
    deadline = time.monotonic() + 60
    while not qmp.exists() and time.monotonic() < deadline:
        if process.poll() is not None:
            log.flush()
            print((out / "qemu.log").read_text(errors="replace")[-4000:])
            raise SystemExit(f"QEMU exited before creating its control socket (rc={process.returncode})")
        time.sleep(0.2)
    with socket.socket(socket.AF_UNIX) as conn:
        conn.settimeout(30)
        conn.connect(str(qmp))
        stream = conn.makefile("rwb")

        def send(payload):
            stream.write(json.dumps(payload).encode() + b"\n")
            stream.flush()
            while True:
                line = stream.readline()
                if not line:
                    raise RuntimeError("QMP closed")
                message = json.loads(line)
                if "return" in message or "error" in message:
                    return message

        send({"execute": "qmp_capabilities"})

        # A cold boot of a live squashfs under TCG takes minutes, and the moment
        # the session is up varies between runs. Both the picture and the
        # session's own report have to agree before this counts.
        # The greeter test has no user session, so nothing reports itself on the
        # serial console: the frame itself is the evidence.
        greeter = os.environ.get("MOALGEBRY_CI_GREETER") == "1"
        wait = int(os.environ.get("BOOT_WAIT_SECONDS", "900"))
        deadline = time.monotonic() + wait
        attempts = 0
        session_up = False
        while time.monotonic() < deadline:
            attempts += 1
            reply = send({"execute": "screendump",
                          "arguments": {"filename": str(frame), "format": "png"}})
            if "error" in reply:
                raise SystemExit(f"screendump failed: {reply['error']}")
            text = serial.read_text(errors="replace") if serial.exists() else ""
            session_up = greeter or "=== shell ===" in text
            colours = pngcheck.distinct_colours(frame)
            print(f"attempt {attempts}: frame {pngcheck.size(frame)} colours {colours} "
                  f"session {'up' if session_up else 'not up'}")
            if session_up and pngcheck.is_desktop_frame(frame):
                break
            time.sleep(20)
            last_attempt = attempts
        # A frame a little later in the same session: a panel that fills in late
        # is a timing artefact, not a layout bug, and the two look identical in
        # one picture.
        if session_up and pngcheck.is_desktop_frame(frame):
            time.sleep(40)
            late = out / "live-desktop-late.png"
            send({"execute": "screendump",
                  "arguments": {"filename": str(late), "format": "png"}})
            print(f"late frame: {pngcheck.size(late)} "
                  f"{pngcheck.distinct_colours(late)} colours")
        else:
            print(text[-6000:])
            if session_up:
                raise SystemExit(
                    "the session reported itself up but the frame is not a desktop: "
                    f"{pngcheck.size(frame)} with {pngcheck.distinct_colours(frame)} colours"
                )
            raise SystemExit(
                "the live session never reported itself on the serial console within "
                f"{wait}s, so no desktop can be claimed"
            )
        # Test-only: the Windows-shaped desktop. Super opens the Start menu, and a
        # click opens the power control inside it, so the frames show the thing he
        # asked for rather than a claim that it works.
        if os.environ.get("STARTMENU_FRAMES") == "1":
            # Super first, because that is how he will open it, and a click on the
            # button second, because a key that no one grabs is not evidence that
            # the menu cannot open.
            send({"execute": "send-key",
                  "arguments": {"keys": [{"type": "qcode", "data": "meta_l"}]}})
            time.sleep(8)
            key_frame = out / "startmenu-key.png"
            send({"execute": "screendump",
                  "arguments": {"filename": str(key_frame), "format": "png"}})
            print(f"startmenu-key: {pngcheck.size(key_frame)} {pngcheck.distinct_colours(key_frame)} colours")

            # Where the Start button is, read from the frame just taken rather than
            # guessed: the button carries the emblem, which is the only saturated
            # cyan in the panel strip. Two earlier runs clicked empty panel because
            # the position was estimated instead of measured.
            spot = pngcheck.accent_centroid(str(out / "live-desktop-late.png"))
            if spot:
                # Click the middle of the panel's height, not the middle of the
                # emblem's pixels: the accent's own centroid sits high in the button.
                start_click = f"{spot[0]:.4f},0.9850"
                print(f"Start button measured at {start_click}")
            else:
                start_click = os.environ.get("START_CLICK", "0.384,0.985")
                print(f"no accent found in the panel; using {start_click}")
            click_at(send, start_click)
            time.sleep(2)
            # A second click on the icon's own centre, in case the first landed on
            # the button's edge rather than inside it.
            if spot:
                click_at(send, f"{spot[0]:.4f},{spot[1]:.4f}")
                time.sleep(4)
            time.sleep(6)
            menu = out / "startmenu.png"
            send({"execute": "screendump",
                  "arguments": {"filename": str(menu), "format": "png"}})
            print(f"startmenu: {pngcheck.size(menu)} {pngcheck.distinct_colours(menu)} colours")

            # The full app list, which is a different view inside the same menu.
            # If it runs past the bottom of the screen the guest is scrolled and a
            # second frame is taken, rather than the list being squeezed to fit.
            if os.environ.get("ALLAPPS_CLICK"):
                click_at(send, os.environ["ALLAPPS_CLICK"])
                time.sleep(5)
                allapps = out / "startmenu-allapps.png"
                send({"execute": "screendump",
                      "arguments": {"filename": str(allapps), "format": "png"}})
                print(f"startmenu-allapps: {pngcheck.size(allapps)} {pngcheck.distinct_colours(allapps)} colours")
                for step in range(1, 3):
                    send({"execute": "send-key",
                          "arguments": {"keys": [{"type": "qcode", "data": "pgdn"}]}})
                    time.sleep(3)
                    more = out / f"startmenu-allapps-{step}.png"
                    send({"execute": "screendump",
                          "arguments": {"filename": str(more), "format": "png"}})
                    print(f"startmenu-allapps-{step}: {pngcheck.size(more)} colours {pngcheck.distinct_colours(more)}")

            click_at(send, os.environ.get("POWER_CLICK", "0.37,0.925"))
            time.sleep(6)
            power = out / "startmenu-power.png"
            send({"execute": "screendump",
                  "arguments": {"filename": str(power), "format": "png"}})
            print(f"startmenu-power: {pngcheck.size(power)} {pngcheck.distinct_colours(power)} colours")

            # A click that must do something, to tell "the Start button did not
            # respond" apart from "no click reaches the session at all". This is
            # the Files icon in the taskbar.
            click_at(send, os.environ.get("CONTROL_CLICK", "0.458,0.985"))
            time.sleep(8)
            control = out / "startmenu-clicktest.png"
            send({"execute": "screendump",
                  "arguments": {"filename": str(control), "format": "png"}})
            print(f"clicktest: {pngcheck.size(control)} {pngcheck.distinct_colours(control)} colours")

        # Test-only showcase frames: the About panel and the lock screen. They
        # are taken from the same run, after the desktop frame, because the
        # branding has to be seen where a user meets it, not just in a picture
        # of an empty desktop.
        # Each wait is longer than the guest's own wait before it announces the
        # window, because a harness that gives up first reports "never appeared"
        # about a window that is still being drawn.
        for marker, name, wait in (("=== welcome shown ===", "welcome.png", 240),
                                   ("=== settings shown ===", "settings.png", 180),
                                   ("=== software shown ===", "software.png", 300),
                                   ("=== about shown ===", "about.png", 180),
                                   ("=== locked ===", "lock-screen.png", 120)):
            if not (out / "showcase").exists():
                break
            waited = 0
            while marker not in text and waited < wait:
                time.sleep(5)
                waited += 5
                text = serial.read_text(errors="replace") if serial.exists() else ""
            if marker not in text:
                print(f"{name}: marker never appeared")
                continue
            # A locked session blanks the display, so a frame taken then is
            # black. Any input wakes the screen and leaves the lock screen up.
            if name == "lock-screen.png":
                send({"execute": "send-key",
                      "arguments": {"keys": [{"type": "qcode", "data": "spc"}]}})
            # The guest holds the window open for 25s after announcing it, so a
            # short settle here lands the frame while the window is up rather
            # than after the guest has closed it.
            time.sleep(5)
            target = out / name
            send({"execute": "screendump",
                  "arguments": {"filename": str(target), "format": "png"}})
            print(f"{name}: {pngcheck.size(target)} {pngcheck.distinct_colours(target)} colours")
finally:
    process.terminate()
    try:
        process.wait(timeout=30)
    except subprocess.TimeoutExpired:
        process.kill()
    log.close()

if not frame.exists() or frame.stat().st_size == 0:
    raise SystemExit("no frame was captured")
head = frame.read_bytes()[:8]
if head.startswith(b"P6") or head.startswith(b"P5"):
    raise SystemExit(
        "QEMU wrote a PPM, which means the guest never reached a graphics mode: "
        "it was still in the boot console when the frame was taken"
    )
if not pngcheck.is_desktop_frame(frame):
    raise SystemExit(
        f"the frame is not a desktop: {pngcheck.size(frame)} with "
        f"{pngcheck.distinct_colours(frame)} colours"
    )
print(f"PASS: {frame} is {pngcheck.size(frame)} with "
      f"{pngcheck.distinct_colours(frame)} colours and the session reported itself up")
