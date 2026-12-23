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
    "-device", "virtio-keyboard-pci,id=kbd0", "-device", "virtio-tablet-pci,id=tab0",
    # A second pointer on a different bus. Hovering reaches the session through the
    # virtio tablet (tooltips appear under the pointer) but no button press has
    # ever registered, and that is either the virtio tablet or the event itself.
    # A usb tablet answers which, because the same click is sent to both.
    "-device", "qemu-xhci,id=xhci", "-device", "usb-tablet,bus=xhci.0,id=tab1",
]
def hover_at(sender, fractions, device=None):
    """Move the pointer and stop there.

    A dock that hides until the pointer comes near it needs a move with no click:
    the click helpers press a button, and a press on a hidden dock is a different
    event from the hover that reveals it.
    """
    fx, fy = (float(part) for part in fractions.split(","))
    x, y = int(fx * 32767), int(fy * 32767)
    for payload in ({"type": "abs", "data": {"axis": "x", "value": x}},
                    {"type": "abs", "data": {"axis": "y", "value": y}}):
        sender({"execute": "input-send-event",
                "arguments": {"events": [payload], **({"device": device} if device else {})}})


def type_text(sender, text, delay=0.12):
    """Type a word into whatever has focus.

    Only the characters a search box needs, because this exists to open one
    application by name and nothing else: letters, digits, space and the dot.
    """
    codes = {character: character for character in "abcdefghijklmnopqrstuvwxyz0123456789"}
    codes[" "] = "space"
    codes["."] = "dot"
    for character in text:
        code = codes.get(character.lower())
        if code is None:
            continue
        sender({"execute": "send-key",
                "arguments": {"keys": [{"type": "qcode", "data": code}]}})
        time.sleep(delay)


def click_at(sender, fractions, label="click", device=None):
    """Move the pointer, then press and release, each as its own event.

    Sent as one batch the motion and the press were coalesced and only the motion
    landed: the pointer hovered (a Files tooltip under it) and nothing was ever
    clicked. A short gap between them gives the guest a chance to process the move
    before the button goes down. Every reply is checked and printed, because a
    rejected button event used to look exactly like a click that did nothing.
    """
    fx, fy = (float(part) for part in fractions.split(","))
    x, y = int(fx * 32767), int(fy * 32767)

    def send_events(events):
        arguments = {"events": events}
        if device:
            arguments["device"] = device
        return sender({"execute": "input-send-event", "arguments": arguments})

    for payload in ({"type": "abs", "data": {"axis": "x", "value": x}},
                    {"type": "abs", "data": {"axis": "y", "value": y}}):
        reply = send_events([payload])
        if "error" in reply:
            print(f"{label}: pointer move rejected: {reply['error']}")
    time.sleep(0.4)
    for down in (True, False):
        reply = send_events([{"type": "btn", "data": {"down": down, "button": "left"}}])
        print(f"{label}: button {'down' if down else 'up'} "
              f"on {device or 'default device'} -> {reply.get('error') or 'accepted'}")
        time.sleep(0.25)

def scroll_at(sender, fractions, clicks, label="scroll"):
    """Wheel over a point, the way a hand scrolls a list.

    A page key needs the menu to hold keyboard focus, which it may not; the wheel
    goes to whatever is under the pointer.
    """
    fx, fy = (float(part) for part in fractions.split(","))
    x, y = int(fx * 32767), int(fy * 32767)
    for payload in ({"type": "abs", "data": {"axis": "x", "value": x}},
                    {"type": "abs", "data": {"axis": "y", "value": y}}):
        sender({"execute": "input-send-event", "arguments": {"events": [payload]}})
    time.sleep(0.4)
    for _ in range(clicks):
        reply = sender({"execute": "input-send-event", "arguments": {"events": [
            {"type": "btn", "data": {"down": True, "button": "wheel-down"}}]}})
        sender({"execute": "input-send-event", "arguments": {"events": [
            {"type": "btn", "data": {"down": False, "button": "wheel-down"}}]}})
        if "error" in reply:
            print(f"{label}: wheel rejected: {reply['error']}")
            return
        time.sleep(0.35)
    print(f"{label}: {clicks} wheel clicks over {fractions}")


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
            # The first frame is the earliest one this harness ever sees, and it is
            # often the boot splash rather than the desktop. It used to be
            # overwritten by the next attempt, so the splash was never looked at: the
            # only screen a person sees before the desktop, and the one nobody had a
            # picture of.
            # The first frames come before the display is up, and say so in 640x480
            # text. The splash is the first frame that is drawn at a real mode, so
            # that is the one worth keeping: it is the only picture of the screen a
            # person sees before the desktop.
            if frame.exists() and not (out / "splash-first.png").exists():
                width, height = pngcheck.size(frame)
                if width >= 1024 and height >= 720:
                    splash = out / "splash-first.png"
                    splash.write_bytes(frame.read_bytes())
                    print(f"splash-first: {pngcheck.size(splash)} "
                          f"{pngcheck.distinct_colours(splash)} colours")
            if "error" in reply:
                raise SystemExit(f"screendump failed: {reply['error']}")
            text = serial.read_text(errors="replace") if serial.exists() else ""
            session_up = greeter or "=== shell ===" in text
            colours = pngcheck.distinct_colours(frame)
            print(f"attempt {attempts}: frame {pngcheck.size(frame)} colours {colours} "
                  f"session {'up' if session_up else 'not up'}")
            if session_up and pngcheck.is_desktop_frame(frame):
                break
            # Every two seconds while the machine is still coming up: the splash is
            # on screen for a few seconds on a fast boot, and a twenty-second wait
            # stepped straight over it.
            time.sleep(2 if attempts < 12 else 20)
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
            def shot(name, wait):
                """Screenshot after a wait. Named shot, not frame: frame is the
                boot loop's Path, and shadowing it made a later frame.exists()
                call an AttributeError on a function."""
                time.sleep(wait)
                path = out / f"{name}.png"
                send({"execute": "screendump",
                      "arguments": {"filename": str(path), "format": "png"}})
                print(f"{name}: {pngcheck.size(path)} {pngcheck.distinct_colours(path)} colours")
                return path

            # The settings window on a real desktop, opened the way a person opens
            # it: the overview, the application's name, Enter. Its corners are drawn
            # by the compositor here, not by a container with no compositor.
            if os.environ.get("SETTINGS_FRAME") == "1":
                send({"execute": "send-key",
                      "arguments": {"keys": [{"type": "qcode", "data": "meta_l"}]}})
                time.sleep(3)
                type_text(send, os.environ.get("SETTINGS_SEARCH", "moalgebry settings"))
                time.sleep(3)
                shot("settings-search", 1)
                send({"execute": "send-key",
                      "arguments": {"keys": [{"type": "qcode", "data": "ret"}]}})
                shot("settings-window", 10)

            # The dock that hides: a frame with the pointer away from it, then one
            # with the pointer at the bottom edge. Both are taken before anything
            # else opens a window over the dock.
            if os.environ.get("DOCK_PEEK") == "1":
                hover_at(send, "0.5,0.35")
                shot("dock-hidden", 6)
                hover_at(send, "0.5,0.997")
                shot("dock-visible", 7)
                hover_at(send, "0.5,0.35")
                shot("dock-hidden-again", 6)

            # Control first: the clock is the shell's own dropdown. It opens at
            # once, launches nothing and cannot be blamed on any extension, so
            # whether it appears is a clean answer to "does a button press reach
            # the session at all". This has to be asked before the Start button,
            # and it is asked once.
            # The welcome window is open on a first boot and sits over the middle
            # of the screen, where the menu opens. Photograph it at native size
            # first, then close it, or the app list is shot through another window.
            if os.environ.get("WELCOME_FRAME"):
                shot("welcome-1920", 2)
            if os.environ.get("CLOSE_WELCOME"):
                click_at(send, os.environ["CLOSE_WELCOME"], "close-welcome")
                shot("startmenu-after-close", 10)

            # Quick settings first, and before anything else can leave a window
            # open over it. The status area is the network and volume icons to the
            # right of the clock; clicking the clock's own pill opens the
            # notification panel instead, which is a different menu.
            if os.environ.get("QS_CLICK"):
                click_at(send, os.environ["QS_CLICK"], "quick-settings")
                shot("quick-settings", 18)
                send({"execute": "send-key",
                      "arguments": {"keys": [{"type": "qcode", "data": "esc"}]}})
                time.sleep(3)

            base = str(out / "live-desktop-late.png")
            clock_spot = os.environ.get("CLOCK_CLICK", "0.883,0.985")
            click_at(send, clock_spot, "clock", None)
            clock = shot("startmenu-clock", 16)
            pointer = None
            if pngcheck.changed_fraction(base, str(clock)) < 0.01:
                print(f"clock: nothing opened on the default pointer "
                      f"({pngcheck.changed_fraction(base, str(clock)):.4f} of the frame changed)")
                click_at(send, clock_spot, "clock-usb", "/machine/peripheral/tab1")
                clock = shot("startmenu-clock-usb", 16)
                moved = pngcheck.changed_fraction(base, str(clock))
                print(f"clock: usb tablet changed {moved:.4f} of the frame")
                if moved >= 0.01:
                    pointer = "/machine/peripheral/tab1"
            else:
                print(f"clock: the shell's own dropdown opened "
                      f"({pngcheck.changed_fraction(base, str(clock)):.4f} of the frame changed)")
            send({"execute": "send-key", "arguments": {"keys": [{"type": "qcode", "data": "esc"}]}})
            time.sleep(2)

            # Super, because that is how he may open it. A key no one grabs is not
            # evidence that the menu cannot open, but it costs one frame.
            send({"execute": "send-key",
                  "arguments": {"keys": [{"type": "qcode", "data": "meta_l"}]}})
            shot("startmenu-key", 14)
            send({"execute": "send-key", "arguments": {"keys": [{"type": "qcode", "data": "esc"}]}})
            time.sleep(2)

            # Where the Start button is, measured from the frame rather than
            # guessed: the button carries the emblem, the only saturated cyan in
            # the panel strip. Two earlier runs clicked empty panel because the
            # position was estimated.
            spot = pngcheck.accent_centroid(str(out / "live-desktop-late.png"))
            if spot:
                start_click = f"{spot[0]:.4f},0.9850"
                print(f"Start button measured at {start_click}")
            else:
                start_click = os.environ.get("START_CLICK", "0.384,0.985")
                print(f"no accent found in the panel; using {start_click}")

            # One click, and only one. The old sequence clicked the button a second
            # time two seconds later "in case the first landed on its edge", which
            # toggles a menu that did open straight back shut before the frame.
            click_at(send, start_click, "start", pointer)
            shot("startmenu", 16)
            shot("startmenu-late", 6)

            # The grid runs past the bottom of the screen. Scroll it rather than
            # shrink it, and photograph each screenful.
            if os.environ.get("STARTMENU_SCROLL"):
                for step in range(1, 1 + int(os.environ["STARTMENU_SCROLL"])):
                    scroll_at(send, os.environ.get("SCROLL_POINT", "0.38,0.62"), 5, f"scroll-{step}")
                    shot(f"startmenu-scroll-{step}", 8)

            # The full app list, which is a different view inside the same menu.
            # If it runs past the bottom of the screen the guest is scrolled and a
            # second frame is taken, rather than the list being squeezed to fit.
            if os.environ.get("ALLAPPS_CLICK"):
                click_at(send, os.environ["ALLAPPS_CLICK"], "allapps")
                shot("startmenu-allapps", 5)
                for step in range(1, 3):
                    send({"execute": "send-key",
                          "arguments": {"keys": [{"type": "qcode", "data": "pgdn"}]}})
                    frame(f"startmenu-allapps-{step}", 3)

            if os.environ.get("POWER_CLICK"):
                click_at(send, os.environ["POWER_CLICK"], "power")
                shot("startmenu-power", 12)

            # Last, so a window it opens cannot sit over anything else that is
            # being photographed: the Files icon in the taskbar, which must open a
            # window if presses reach the session.
            click_at(send, os.environ.get("CONTROL_CLICK", "0.458,0.985"), "files")
            shot("startmenu-clicktest", 16)

            # The whole look in one frame, when it is asked for: the Files window
            # the click above opened, the settings window beside it, and the power
            # entries inside the Start menu over both. A look is judged by what a
            # person sees together, and separate pictures of each part let a
            # mismatch between them go unseen.
            if os.environ.get("LOOK_FRAME") == "1":
                # Close whatever the steps above left open first: a menu that is
                # still up takes the typing meant for the overview, and the frame
                # then shows a search box inside the Start menu instead of the
                # settings window it was supposed to be a picture of.
                hover_at(send, "0.86,0.30")
                click_at(send, "0.86,0.30", "close-menu")
                time.sleep(3)
                send({"execute": "send-key",
                      "arguments": {"keys": [{"type": "qcode", "data": "meta_l"}]}})
                time.sleep(3)
                type_text(send, os.environ.get("SETTINGS_SEARCH", "moalgebry settings"))
                time.sleep(3)
                send({"execute": "send-key",
                      "arguments": {"keys": [{"type": "qcode", "data": "ret"}]}})
                shot("look-windows", 12)
                click_at(send, start_click, "look-start", pointer)
                shot("look-menu", 14)
                if os.environ.get("POWER_CLICK"):
                    click_at(send, os.environ["POWER_CLICK"], "look-power")
                    shot("look-power", 10)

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
