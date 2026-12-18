"""Which video devices can see infrared.

Shared by the welcome window and its privileged helper, so the row and the
decision to install anything cannot disagree about whether a camera is there.

Linux has no "this is an infrared camera" flag on a device, so it is identified
by what the device can actually produce: a V4L2 capture node whose every pixel
format is greyscale. That is how the IR stream of a Windows Hello style camera
presents itself, as a second video node beside the colour one, and a colour
camera never enumerates greyscale only. A monochrome industrial camera would
also answer yes; nothing in this image ships one, and a false positive only
offers a setup step that then finds no usable face model.
"""
import fcntl
import glob
import os
import struct

V4L2_CAP_VIDEO_CAPTURE = 0x00000001
VIDIOC_QUERYCAP = 0x80685600
VIDIOC_ENUM_FMT = 0xC0405620
GREY_FORMATS = {b"GREY", b"Y8  ", b"Y10 ", b"Y12 ", b"Y16 ", b"Y8", b"Y10", b"Y12", b"Y16"}


def cameras():
    """Every video node that can only produce greyscale, named the way udev names it."""
    found = []
    for node in sorted(glob.glob("/dev/video*")):
        try:
            fd = os.open(node, os.O_RDWR | os.O_NONBLOCK)
        except OSError:
            continue
        try:
            cap = bytearray(104)
            try:
                fcntl.ioctl(fd, VIDIOC_QUERYCAP, cap)
            except OSError:
                continue
            capabilities = struct.unpack_from("<I", cap, 84)[0]
            device_caps = struct.unpack_from("<I", cap, 88)[0]
            caps = device_caps or capabilities
            if not caps & V4L2_CAP_VIDEO_CAPTURE:
                continue
            formats, index = [], 0
            while True:
                desc = bytearray(64)
                struct.pack_into("<II", desc, 0, index, 1)  # index, V4L2_BUF_TYPE_VIDEO_CAPTURE
                try:
                    fcntl.ioctl(fd, VIDIOC_ENUM_FMT, desc)
                except OSError:
                    break
                formats.append(bytes(desc[44:48]))
                index += 1
            if formats and all(fmt in GREY_FORMATS for fmt in formats):
                name = ""
                try:
                    name = open(f"/sys/class/video4linux/{os.path.basename(node)}/name").read().strip()
                except OSError:
                    pass
                found.append(name or node)
        finally:
            os.close(fd)
    return found


def any_camera():
    """Every video node this machine has, infrared or not.

    The welcome window needs the difference: an infrared camera is what makes face
    sign-in safe, and a colour camera is what makes it a door a printed photograph
    can open. With no video node at all there is no row to show.
    """
    return sorted(glob.glob("/dev/video*"))


if __name__ == "__main__":
    import sys

    if "--any" in sys.argv[1:]:
        nodes = any_camera()
        print("\n".join(nodes))
        raise SystemExit(0 if nodes else 1)
    devices = cameras()
    print("\n".join(devices))
    raise SystemExit(0 if devices else 1)
