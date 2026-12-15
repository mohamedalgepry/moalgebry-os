"""Install the built ISO onto a disposable disk and prove the result boots.

The point of this test is the whole path a person takes: boot the live image,
run the installer, let it write the disk, then boot that disk and see a desktop.
Nothing here is allowed to pass on a frame that is really a boot console, and the
installed boot is only accepted when the serial console shows the installed
system's own hostname, which the live image never uses.
"""
import json
import os
import shutil
import socket
import subprocess
import sys
import time
from pathlib import Path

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
cmd = [
    "qemu-system-x86_64", "-machine", "q35", "-accel", "tcg,thread=multi",
    "-m", "4096", "-smp", "2", "-nodefaults",
    "-drive", f"file={disk},format=raw,if=virtio",
    "-cdrom", str(iso),
    "-boot", "d", "-vga", "std",
    "-display", "none",
    "-qmp", f"unix:{qmp},server=on,wait=off",
    "-serial", "file:" + str(serial),
]
process = subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT)

MIN_W, MIN_H = 1024, 700


def png_size(path):
    try:
        head = path.read_bytes()[:24]
    except OSError:
        return None
    if not head.startswith(b"\x89PNG"):
        return None
    return int.from_bytes(head[16:20], "big"), int.from_bytes(head[20:24], "big")


def colours(path):
    identify = shutil.which("identify")
    if not identify:
        return None
    result = subprocess.run([identify, "-format", "%k", str(path)],
                            capture_output=True, text=True)
    try:
        return int(result.stdout.strip())
    except ValueError:
        return None


try:
    deadline = time.monotonic() + 120
    while not qmp.exists() and time.monotonic() < deadline:
        if process.poll() is not None:
            log.flush()
            print((out / "qemu.log").read_text(errors="replace")[-4000:])
            raise SystemExit(f"QEMU exited before its control socket appeared (rc={process.returncode})")
        time.sleep(0.2)
    conn = socket.socket(socket.AF_UNIX)
    conn.settimeout(60)
    conn.connect(str(qmp))
    stream = conn.makefile("rwb")

    def send(payload):
        stream.write(json.dumps(payload).encode() + b"\n")
        stream.flush()
        while True:
            line = stream.readline()
            if not line:
                raise RuntimeError("QMP closed the connection")
            message = json.loads(line)
            if "return" in message or "error" in message:
                return message

    send({"execute": "qmp_capabilities"})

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
            size = png_size(path)
            count = colours(path)
            print(f"{label} attempt {attempt}: frame {size} colours {count}")
            if size and size[0] >= MIN_W and size[1] >= MIN_H and (count is None or count > 8):
                return True
            time.sleep(20)
        return False

    def serial_text():
        return serial.read_text(errors="replace")

    # 1. The live desktop has to come up before the installer can be trusted to.
    live = out / "live-desktop.png"
    if not wait_for_desktop(live, int(os.environ.get("BOOT_WAIT_SECONDS", "300")), "live"):
        raise SystemExit("the live image never reached a real desktop frame")

    # 2. The unattended install runs from the live session and reports on the
    #    serial console. Waiting on its own marker is what makes this a test of
    #    the installer rather than a test of a sleep.
    install_deadline = time.monotonic() + int(os.environ.get("INSTALL_WAIT_SECONDS", "2700"))
    marker = "=== ci-install rc="
    while time.monotonic() < install_deadline:
        text = serial_text()
        if marker in text:
            tail = text[text.rindex(marker):].splitlines()[0]
            print(tail)
            if "rc=0" not in tail:
                print(text[-6000:])
                raise SystemExit(f"the installer failed: {tail}")
            break
        if process.poll() is not None:
            print(serial_text()[-6000:])
            raise SystemExit(f"QEMU exited during the install (rc={process.returncode})")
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

    serial.write_text("")
    send({"execute": "system_reset"})

    # 4. The installed system has to boot on its own and show a desktop. Its
    #    hostname is the preseeded one, which the live image never uses, so the
    #    serial console is proof of which system answered.
    installed = out / "installed-desktop.png"
    booted = wait_for_desktop(installed, int(os.environ.get("REBOOT_WAIT_SECONDS", "420")), "installed")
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
    print("PASS: installed, rebooted from the disk, and reached a desktop")
finally:
    process.terminate()
    try:
        process.wait(timeout=30)
    except subprocess.TimeoutExpired:
        process.kill()
    log.close()
