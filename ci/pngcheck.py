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


def rows(path):
    """Yield (y, row_bytes, channels) for every row of an 8-bit RGB/RGBA PNG."""
    try:
        data = open(path, "rb").read()
    except OSError:
        return
    header, idat = None, bytearray()
    for kind, body in _chunks(data):
        if kind == b"IHDR":
            header = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            idat += body
        elif kind == b"IEND":
            break
    if not header:
        return
    width, height, depth, colour_type, _comp, _filt, interlace = header
    if depth != 8 or interlace != 0 or colour_type not in (2, 6):
        return
    channels = 3 if colour_type == 2 else 4
    stride = width * channels
    try:
        raw = zlib.decompress(bytes(idat))
    except zlib.error:
        return
    previous = bytearray(stride)
    pos = 0
    for row in range(height):
        if pos >= len(raw):
            return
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
                up = previous[i]
                upleft = previous[i - channels] if i >= channels else 0
                line[i] = (line[i] + _paeth(left, up, upleft)) & 0xFF
        previous = line
        yield row, line, channels


def accent_centroid(path, y_from_fraction=0.96):
    """Where our cyan accent sits in the bottom strip of the frame, as x/y fractions.

    The Start button carries the emblem, which is the only cyan in the panel, so
    finding the accent finds the button without anyone guessing coordinates.
    """
    if not rows(path):
        return None
    data = list(rows(path))
    if not data:
        return None
    height = data[-1][0] + 1
    width = len(data[0][1]) // data[0][2]
    start = int(height * y_from_fraction)
    xs, ys = [], []
    for y, line, channels in data:
        if y < start:
            continue
        for x in range(width):
            i = x * channels
            r, g, b = line[i], line[i + 1], line[i + 2]
            # Only the emblem's own colour: the panel is translucent, so a loose
            # test matches the whole strip and its centroid lands in the middle of
            # the screen, which is where two clicks went instead of the button.
            if r < 80 and g > 190 and b > 210:
                xs.append(x)
                ys.append(y)
    if not xs:
        return None
    return (sum(xs) / len(xs) / width, sum(ys) / len(ys) / height)


def changed_fraction(a, b, step=8):
    """How much of the picture changed between two frames, as a fraction 0..1.

    A dropdown that opened changes a visible block of the screen; a pointer that
    moved changes a few pixels. Comparing the two frames is how the harness tells
    "the click did nothing" from "the click opened the thing" without anyone
    looking at the picture during the run.
    """
    ra, rb = rows(a), rows(b)
    if not ra or not rb:
        return 0.0
    total = changed = 0
    for (ya, la, ca), (_yb, lb, cb) in zip(ra, rb):
        if ca != cb:
            return 0.0
        for x in range(0, len(la), ca * step):
            total += 1
            if la[x:x + ca] != lb[x:x + cb]:
                changed += 1
    return changed / total if total else 0.0
