"""Decide whether a captured frame is really a desktop, without extra tools.

A screendump of a guest that never reached a graphics mode comes back either as
a PPM, or as a PNG of one flat colour. Both look like "a frame was captured" to a
script that only checks the file exists, which is how a black screen passed as a
successful boot before. This counts real pixels with the standard library so the
check cannot silently disappear when a tool is missing from the runner.
"""
import struct
import zlib


def size(path):
    """Width and height from the PNG header, or None if it is not a PNG."""
    try:
        head = open(path, "rb").read(24)
    except OSError:
        return None
    if not head.startswith(b"\x89PNG"):
        return None
    return struct.unpack(">II", head[16:24])


def _chunks(data):
    pos = 8
    while pos < len(data):
        length, kind = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + length]
        yield kind, body
        pos += 12 + length


def _paeth(a, b, c):
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    return b if pb <= pc else c


def distinct_colours(path, sample=7):
    """How many different pixel values the frame contains, or None if unreadable."""
    try:
        data = open(path, "rb").read()
    except OSError:
        return None
    header, idat = None, bytearray()
    for kind, body in _chunks(data):
        if kind == b"IHDR":
            header = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            idat += body
        elif kind == b"IEND":
            break
    if not header:
        return None
    width, height, depth, colour_type, _comp, _filt, interlace = header
    if depth != 8 or interlace != 0 or colour_type not in (2, 6):
        return None
    channels = 3 if colour_type == 2 else 4
    stride = width * channels
    try:
        raw = zlib.decompress(bytes(idat))
    except zlib.error:
        return None
    colours = set()
    previous = bytearray(stride)
    pos = 0
    for row in range(height):
        if pos >= len(raw):
            break
        filter_type = raw[pos]
        pos += 1
        line = bytearray(raw[pos:pos + stride])
        pos += stride
        if filter_type == 1:
            for i in range(channels, stride):
                line[i] = (line[i] + line[i - channels]) & 0xFF
        elif filter_type == 2:
            for i in range(stride):
                line[i] = (line[i] + previous[i]) & 0xFF
        elif filter_type == 3:
            for i in range(stride):
                left = line[i - channels] if i >= channels else 0
                line[i] = (line[i] + ((left + previous[i]) >> 1)) & 0xFF
        elif filter_type == 4:
            for i in range(stride):
                left = line[i - channels] if i >= channels else 0
                up_left = previous[i - channels] if i >= channels else 0
                line[i] = (line[i] + _paeth(left, previous[i], up_left)) & 0xFF
        previous = line
        if row % sample:
            continue
        for i in range(0, stride, channels * 4):
            colours.add(bytes(line[i:i + 3]))
            if len(colours) > 64:
                return len(colours)
    return len(colours)


def is_desktop_frame(path, min_width=1024, min_height=700, min_colours=8):
    """True only for a frame wide enough to be a desktop and not one flat colour."""
    dims = size(path)
    if not dims or dims[0] < min_width or dims[1] < min_height:
        return False
    count = distinct_colours(path)
    if count is None:
        return False
    return count >= min_colours
