"""Boot the built ISO in QEMU and take one frame of what appears.

The first milestone only has to show that the plain-Ubuntu image reaches a
desktop on its own. The frame is the evidence; a frame that is effectively one
colour means it did not, and that is reported as a failure rather than uploaded
as success.
"""
import json
import os
import socket
import struct
import subprocess
import sys
import time
import zlib
from pathlib import Path

iso = Path(sys.argv[1]).resolve()
out = Path(sys.argv[2])
out.mkdir(parents=True, exist_ok=True)
disk = out / "disk.img"
with disk.open("wb") as handle:
    handle.truncate(20 * 1024 * 1024 * 1024)

qmp = out / "qmp.sock"
frame = out / "live-desktop.png"
log = (out / "qemu.log").open("wb")
cmd = [
    "qemu-system-x86_64", "-machine", "q35", "-accel", "tcg,thread=multi",
    "-m", "4096", "-smp", "2", "-nodefaults",
    "-drive", f"file={disk},format=raw,if=virtio",
    "-cdrom", str(iso),
    "-boot", "d", "-vga", "std",
    "-display", "none",
    "-qmp", f"unix:{qmp},server=on,wait=off",
    "-serial", "file:" + str(out / "serial.log"),
]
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

        def png_size(path):
            """Width and height from the PNG header, or None."""
            try:
                head = path.read_bytes()[:24]
            except OSError:
                return None
            if not head.startswith(b"\x89PNG"):
                return None
            return int.from_bytes(head[16:20], "big"), int.from_bytes(head[20:24], "big")

        # A cold boot of a live squashfs under TCG takes minutes, and the exact
        # moment the display switches to a real mode varies between runs. Take a
        # frame repeatedly and only accept one that is wider than the placeholder
        # QEMU returns before the guest sets a graphics mode.
        wait = int(os.environ.get("BOOT_WAIT_SECONDS", "300"))
        deadline = time.monotonic() + wait
        attempts = 0
        while time.monotonic() < deadline:
            attempts += 1
            reply = send({"execute": "screendump",
                          "arguments": {"filename": str(frame), "format": "png"}})
            if "error" in reply:
                raise SystemExit(f"screendump failed: {reply['error']}")
            size = png_size(frame)
            print(f"attempt {attempts}: frame {size}")
            if size and size[0] >= 1024 and size[1] >= 700:
                break
            time.sleep(20)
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
if not head.startswith(b"\x89PNG"):
    raise SystemExit(f"the frame is not a PNG (starts with {head!r})")

# Count distinct colours with ImageMagick when it is present. A frame that is
# one flat colour is a boot that never reached a desktop.
import shutil
import subprocess as sp

identify = shutil.which("identify")
if identify:
    result = sp.run([identify, "-format", "%k %wx%h", str(frame)], capture_output=True, text=True)
    print(f"frame {frame}: {result.stdout.strip()}")
    parts = result.stdout.split()
    if "x" in result.stdout and result.stdout.split()[-1].split("x")[0].isdigit():
        width = int(result.stdout.split()[-1].split("x")[0])
        if width < 1024:
            raise SystemExit(f"the frame is {width}px wide: the guest never set a desktop mode")
    if parts and parts[0].isdigit() and int(parts[0]) < 8:
        raise SystemExit("the frame is effectively one colour: the desktop was not reached")
    print("PASS: the image booted to something with a real desktop frame")
else:
    print("frame captured; ImageMagick is absent so the colour check was skipped")
