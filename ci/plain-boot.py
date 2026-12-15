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
        # A cold boot of a live squashfs under TCG needs minutes; wait for the
        # greeter or the desktop, then take one frame.
        time.sleep(int(os.environ.get("BOOT_WAIT_SECONDS", "420")))
        reply = send({"execute": "screendump", "arguments": {"filename": str(frame)}})
        if "error" in reply:
            raise SystemExit(f"screendump failed: {reply['error']}")
finally:
    process.terminate()
    try:
        process.wait(timeout=30)
    except subprocess.TimeoutExpired:
        process.kill()
    log.close()

if not frame.exists() or frame.stat().st_size == 0:
    raise SystemExit("no frame was captured")


def sampled_colours(blob):
    """Distinct colours in a PNG written by QEMU, without third-party modules."""
    pos, width, height, colour, pixels = 8, 0, 0, 0, b""
    while pos < len(blob):
        length = struct.unpack(">I", blob[pos:pos + 4])[0]
        kind = blob[pos + 4:pos + 8]
        body = blob[pos + 8:pos + 8 + length]
        if kind == b"IHDR":
            width, height, _depth, colour = struct.unpack(">IIBB", body[:10])
        elif kind == b"IDAT":
            pixels += body
        pos += 12 + length
    raw = zlib.decompress(pixels)
    channels = {2: 3, 6: 4, 0: 1}[colour]
    stride = width * channels
    seen = set()
    previous = bytearray(stride)
    offset = 0
    for _ in range(height):
        filter_type = raw[offset]
        offset += 1
        line = bytearray(raw[offset:offset + stride])
        offset += stride
        for index in range(stride):
            if filter_type == 1:
                line[index] = (line[index] + (line[index - channels] if index >= channels else 0)) & 0xFF
            elif filter_type == 2:
                line[index] = (line[index] + previous[index]) & 0xFF
        previous = line
        step = channels * 7
        for index in range(0, stride, step):
            seen.add(bytes(line[index:index + 3]))
        if len(seen) > 64:
            break
    return seen


colours = sampled_colours(frame.read_bytes())
print(f"frame {frame} distinct colours sampled: {len(colours)}")
if len(colours) < 8:
    raise SystemExit("the frame is effectively one colour: the desktop was not reached")
print("PASS: the image booted to something with a real desktop frame")
