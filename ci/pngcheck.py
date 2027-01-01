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


def changed_fraction(before, after, tolerance=8):
    """Fraction of pixels that differ between two frames, 0.0 to 1.0.

    The harness asks "did a press open anything?" by comparing a frame taken
    before the click with the one after it. This function was called from
    plain-boot.py but had been dropped from this module, so the run died with an
    AttributeError right after the first click instead of photographing the menu.
    """
    first, second = size(before), size(after)
    if not first or not second or first != second:
        return 1.0
    total = 0
    changed = 0
    for (_, line_a, channels_a), (_, line_b, _channels_b) in zip(rows(before), rows(after)):
        if len(line_a) != len(line_b):
            return 1.0
        for i in range(0, len(line_a), channels_a):
            total += 1
            if (abs(line_a[i] - line_b[i]) > tolerance
                    or abs(line_a[i + 1] - line_b[i + 1]) > tolerance
                    or abs(line_a[i + 2] - line_b[i + 2]) > tolerance):
                changed += 1
    if not total:
        return 1.0
    return changed / total


def changed_fraction_in(before, after, bounds, tolerance=8):
    """How much of one proportional region changed between two frames.

    A page repaints its text when a box toggles, so a whole-frame comparison calls
    a checkbox press "more than a checkbox". The region is what the check meant.
    """
    dims = size(before)
    if not dims:
        return 1.0
    width, height = dims
    left, top, right, bottom = bounds
    x0, x1 = int(width * left), int(width * right)
    y0, y1 = int(height * top), int(height * bottom)
    changed = 0
    total = 0
    for (y, line_a, channels), (_y, line_b, _c) in zip(rows(before), rows(after)):
        if y < y0:
            continue
        if y >= y1:
            break
        for x in range(x0, x1):
            i = x * channels
            total += 1
            if (abs(line_a[i] - line_b[i]) > tolerance
                    or abs(line_a[i + 1] - line_b[i + 1]) > tolerance
                    or abs(line_a[i + 2] - line_b[i + 2]) > tolerance):
                changed += 1
    if not total:
        return 0.0
    return changed / total


def accent_centroid(path, y_from_fraction=0.96):
    """Where our cyan accent sits in the bottom strip of the frame, as x/y fractions.

    The Start button carries the emblem, which is the only cyan in the panel, so
    finding the accent finds the button without anyone guessing coordinates.

    Leftmost cluster, not the average of everything cyan: once the welcome window
    was open, its running entry in the taskbar carried the same emblem, and the
    average of the two emblems landed between them - on empty panel, so the click
    did nothing and the run had no Start menu.
    """
    data = list(rows(path))
    if not data:
        return None
    height = len(data)
    first = int(height * y_from_fraction)
    columns = {}
    for y, line, channels in data:
        if y < first:
            continue
        for x in range(0, len(line), channels):
            r, g, b = line[x], line[x + 1], line[x + 2]
            # Our accent is a saturated cyan: strong blue and green, weak red.
            if b > 180 and g > 140 and r < 120:
                columns.setdefault(x // channels, []).append(y)
    if not columns:
        return None
    xs = sorted(columns)
    # Group the hits into clusters that are close together, then take the first.
    clusters = [[xs[0]]]
    for x in xs[1:]:
        if x - clusters[-1][-1] <= 40:
            clusters[-1].append(x)
        else:
            clusters.append([x])
    cluster = clusters[0]
    ys = [y for x in cluster for y in columns[x]]
    # The frame's own width, not the rightmost cyan pixel: dividing by that put
    # the button at 0.41 of the width when it sits at 0.38.
    _y, first_line, channels = data[0]
    width = (len(first_line) // channels) or 1
    height_total = height or 1
    return (sum(cluster) / len(cluster) / width, sum(ys) / len(ys) / height_total)




def window_corner(path, threshold=200, top_fraction=0.05, bottom_fraction=0.90, min_run=300):
    """The installer window's bottom-right corner, in pixels.

    Found as the right end of the longest bright run on a row, so that white
    text on the desktop (an icon label, the clock in the panel) cannot be
    mistaken for the window: the window's page is hundreds of pixels wide, a
    label is not. Rows are limited to the band above the panel for the same
    reason.
    """
    dims = size(path)
    if not dims:
        return None
    width, height = dims
    right = bottom = None
    for y, line, channels in rows(path):
        if y < height * top_fraction or y > height * bottom_fraction:
            continue
        run_start = None
        best = (0, None)
        for x in range(0, len(line), channels):
            bright = (line[x] + line[x + 1] + line[x + 2]) / 3 >= threshold
            if bright and run_start is None:
                run_start = x
            elif not bright and run_start is not None:
                length = x - run_start
                if length > best[0]:
                    best = (length, x // channels - 1)
                run_start = None
        if run_start is not None:
            length = len(line) - run_start
            if length > best[0]:
                best = (length, (len(line) - channels) // channels)
        if best[0] < min_run:
            continue
        if right is None or best[1] > right:
            right = best[1]
        bottom = y
    if right is None or bottom is None:
        return None
    return right, bottom


def window_edges(path, threshold=200, top_fraction=0.05, bottom_fraction=0.94, min_run=300):
    """The installer window's left edge and bottom, in pixels.

    window_corner finds the *right* end of the page, which is the window's edge only
    when the sidebar is on the left. In a right-to-left session the dark sidebar sits
    on the right, so the bright run ends at the sidebar and the corner is the sidebar's
    left edge - 197px inside the window on a 1920x1080 frame, which is why a mirrored
    click landed on empty space. The run's *start* is the window's left edge in that
    layout, and that is what this returns.
    """
    dims = size(path)
    if not dims:
        return None
    width, height = dims
    left = bottom = None
    for y, line, channels in rows(path):
        if y < height * top_fraction or y > height * bottom_fraction:
            continue
        run_start = None
        best = (0, None, None)
        for x in range(0, len(line), channels):
            bright = (line[x] + line[x + 1] + line[x + 2]) / 3 >= threshold
            if bright and run_start is None:
                run_start = x
            elif not bright and run_start is not None:
                length = x - run_start
                if length > best[0]:
                    best = (length, run_start // channels, x // channels - 1)
                run_start = None
        if run_start is not None:
            length = len(line) - run_start
            if length > best[0]:
                best = (length, run_start // channels, (len(line) - channels) // channels)
        if best[0] < min_run:
            continue
        if left is None or best[0] > 0:
            left = best[1] if left is None else min(left, best[1])
        bottom = y
    if left is not None and bottom is not None:
        return left, bottom
    # The window is dark now, so there is no bright run to measure and this returned
    # None on every frame of a dark installer - which is what made step_highlight
    # answer "no step list" on every page and stopped run 53184860574 at the welcome
    # page. A window's body is one flat colour across its whole width while the
    # wallpaper behind it is not, so the longest run of one colour is the window.
    return _uniform_run_edges(path)


def _uniform_run_edges(path, top_fraction=0.05, bottom_fraction=0.94,
                       min_run=300, tolerance=3):
    """The window's left edge and bottom by its longest single-colour run."""
    dims = size(path)
    if not dims:
        return None
    width, height = dims
    left = bottom = None
    for y, line, channels in rows(path):
        if y < height * top_fraction or y > height * bottom_fraction:
            continue
        best = (0, None)
        run_start = 0
        base = (line[0], line[1], line[2])
        for x in range(channels, len(line), channels):
            pixel = (line[x], line[x + 1], line[x + 2])
            if (abs(pixel[0] - base[0]) > tolerance
                    or abs(pixel[1] - base[1]) > tolerance
                    or abs(pixel[2] - base[2]) > tolerance):
                length = x // channels - run_start
                if length > best[0]:
                    best = (length, run_start)
                run_start = x // channels
                base = pixel
        length = (len(line) // channels) - run_start
        if length > best[0]:
            best = (length, run_start)
        if best[0] < min_run:
            continue
        left = best[1] if left is None else min(left, best[1])
        bottom = y
    if left is None or bottom is None:
        return None
    return left, bottom


def forward_point(path, dx=139, dy=19):
    """Where the forward (Next) button sits, as a fraction of the whole frame.

    Measured from the window's own corner, not from the screen: the same button
    sat 139px left of and 19px above that corner on a 1280x800 frame and on a
    1920x1080 one. Aiming at a fixed fraction of the screen instead missed it
    for 44 minutes on the larger screen while the installer sat on Location.
    """
    dims = size(path)
    corner = window_corner(path)
    if not dims or not corner:
        return None
    right, bottom = corner
    x = max(0, right - dx)
    y = max(0, bottom - dy)
    return round(x / dims[0], 4), round(y / dims[1], 4)


def region_fraction(path, bounds, match):
    """Fraction of the pixels in a proportional screen region that match."""
    dims = size(path)
    if not dims:
        return 1.0
    width, height = dims
    if width < 1024 or height < 700:
        return 1.0
    left, top, right, bottom = bounds
    total = 0
    count = 0
    for y, line, channels in rows(path):
        if y < int(height * top):
            continue
        if y >= int(height * bottom):
            break
        total += int(width * right) - int(width * left)
        for x in range(int(width * left), int(width * right)):
            i = x * channels
            if match(line[i], line[i + 1], line[i + 2]):
                count += 1
    return count / total if total else 1.0


def interface_pixels(path, bounds, match, minimum):
    """Count matching pixels in a proportional screen region, not wallpaper."""
    width, height = size(path) or (0, 0)
    if width < 1024 or height < 700:
        return False
    left, top, right, bottom = bounds
    count = 0
    for y, line, channels in rows(path):
        if y >= int(height * bottom):
            return False
        if y < int(height * top):
            continue
        for x in range(int(width * left), int(width * right)):
            i = x * channels
            if match(line[i], line[i + 1], line[i + 2]):
                count += 1
                if count >= minimum:
                    return True
    return False


def count_colour(path, match, bounds=(0.0, 0.0, 1.0, 1.0), step=2, limit=400000):
    """How many pixels of the frame match, sampled every `step` pixels.

    has_welcome_button answers yes or no inside one fixed band, and a band measured
    on one window size answers "not there" about a window that is on the screen at
    another size or in the other colour scheme: the Welcome's primary button is
    #12D8EE in the dark scheme and #0096B4 in the light one, and only the first
    passes that test. This counts over the whole frame instead, so a run can say how
    much of the window's own accent colour is on the screen without deciding
    anything by itself.
    """
    width, height = size(path) or (0, 0)
    if width < 64 or height < 64:
        return 0
    left, top, right, bottom = bounds
    count = 0
    for y, line, channels in rows(path):
        if y >= int(height * bottom):
            break
        if y < int(height * top) or y % step:
            continue
        for x in range(int(width * left), int(width * right), step):
            i = x * channels
            if match(line[i], line[i + 1], line[i + 2]):
                count += 1
                if count >= limit:
                    return count
    return count


def colour_centroid(path, match, bounds=(0.0, 0.0, 1.0, 1.0), minimum=200):
    """Centre of the biggest cluster of matching pixels, as x/y fractions.

    A button that carries a known colour - the accent on a suggested action, the
    red of a destructive one - is found by its colour rather than by a coordinate
    somebody measured once. The settings window's own layout, the language and the
    session's direction all move such a button; its colour does not.

    The biggest cluster, not the average of every match: two buttons of the same
    colour on one page averaged into the empty space between them, which is the
    same mistake the Start button's search made.
    """
    dims = size(path)
    if not dims:
        return None
    width, height = dims
    left, top, right, bottom = bounds
    x0, x1 = int(width * left), int(width * right)
    y0, y1 = int(height * top), int(height * bottom)
    cells = {}
    total = 0
    for y, line, channels in rows(path):
        if y < y0:
            continue
        if y >= y1:
            break
        for x in range(x0, x1):
            i = x * channels
            if match(line[i], line[i + 1], line[i + 2]):
                total += 1
                cells.setdefault((x // 50, y // 50), []).append((x, y))
    if total < minimum or not cells:
        return None
    # Merge touching cells so one button stays one cluster, then keep the largest.
    seen = set()
    best = []
    for start in cells:
        if start in seen:
            continue
        cluster = []
        queue = [start]
        seen.add(start)
        while queue:
            cell = queue.pop()
            cluster.extend(cells[cell])
            cx, cy = cell
            for dx in (-1, 0, 1):
                for dy in (-1, 0, 1):
                    neighbour = (cx + dx, cy + dy)
                    if neighbour in cells and neighbour not in seen:
                        seen.add(neighbour)
                        queue.append(neighbour)
        if len(cluster) > len(best):
            best = cluster
    if len(best) < minimum:
        return None
    xs = [point[0] for point in best]
    ys = [point[1] for point in best]
    return (sum(xs) / len(xs) / width, sum(ys) / len(ys) / height, len(best))


def has_session_panel(path):
    # GDM uses the same wallpaper but has no task bar along the bottom.
    #
    # The bar is found by its clock, at the bottom right, because that is the one thing
    # on it that does not depend on what is open. The middle of the bar was counted
    # before, and the count there is only the app icons in the dock: on the bios run of
    # 26 December the window had closed and the panel was on the screen with its clock
    # reading 12:39, but the dock held one emblem and the middle of the bar counted 178
    # bright pixels against a threshold of 450, so the run failed on a desktop it had
    # already photographed. The same frame counts 461 in the clock's own part of the
    # bar, and the frames with the window open count 446 and 446 there: the clock does
    # not move when a window opens or closes.
    return interface_pixels(path, (0.84, 0.955, 0.98, 0.998),
                            lambda r, g, b: max(r, g, b) > 110, 300)


def has_run_dialog(path):
    """Whether GNOME's run-a-command dialog is on the screen.

    The dialog is a plain mid-grey panel - #36363a in these frames - covering about a
    sixth of the screen, and the wallpaper behind it is a dark teal, so the test is the
    grey panel itself rather than "the screen changed". In the run of 27 December the
    panel was still filling its pinned icons when the baseline frame was taken, so the
    icons arriving changed the screen and were read as the dialog: every command went
    nowhere while the run believed it was typing into a dialog that had never opened.
    """
    return interface_pixels(path, (0.42, 0.40, 0.58, 0.55),
                            lambda r, g, b: 45 <= r <= 95 and abs(r - g) < 10 and abs(g - b) < 12,
                            12000)


def has_welcome_button(path):
    # Whether the first-run window is on the frame, by the accent colour of its primary
    # button: #12D8EE in the dark scheme, #0096B4 in the light one.
    #
    # This used to look in one fixed band, measured on a maximised window. The window
    # opens at its own size, so its Finish setup button sits at 0.29 of the width and
    # 0.75 of the height, and the band at 0.58-0.66 by 0.77-0.80 never matched: the
    # runs of 26 December photographed the window, counted 1278 accent pixels inside
    # it, and reported it missing on both firmwares. The panel's own emblem carries
    # the same colour and counts 19, so the whole frame is counted with a threshold
    # well above it.
    dark = count_colour(path, lambda r, g, b: r < 60 and g > 175 and b > 175)
    if dark > 600:
        return True
    light = count_colour(path, lambda r, g, b: r < 40 and 120 < g < 175 and 150 < b < 210)
    return light > 250


def tab_centres(path, band=(0.010, 0.032), brightness=150, gap=12, min_width=6):
    """Where the labels along the top strip sit, as fractions of the width.

    The strip is the only place the page names are drawn, so measuring it in the
    frame that is about to be clicked says where the tabs are on this window, at
    this size, in this language. The positions differ between a window that has
    just opened and one that has been maximised, and a set of constants measured
    on the wrong one put every click one tab to the right.
    """
    dimensions = size(path)
    if not dimensions:
        return []
    width, height = dimensions
    columns = {}
    for y, line, channels in rows(path):
        if not (band[0] <= y / height <= band[1]):
            continue
        for x in range(width):
            r = line[x * channels]
            g = line[x * channels + 1]
            b = line[x * channels + 2]
            if r > brightness and g > brightness and b > brightness:
                columns[x] = columns.get(x, 0) + 1
    marked = sorted(x for x, count in columns.items() if count >= 2)
    runs = []
    for x in marked:
        if runs and x - runs[-1][-1] <= gap:
            runs[-1].append(x)
        else:
            runs.append([x])
    centres = [(run[0] + run[-1]) / 2 / width for run in runs if len(run) >= min_width]
    # The search button and the close button sit at the ends of the same strip.
    return [centre for centre in centres if 0.05 < centre < 0.95]


def lit_tab(path, band=(0.024, 0.036), brightness=40, gap=8, min_width=30):
    """Centre of the tab that is lit up, as a fraction of the width, or None.

    The tab a window is showing carries a lighter background than the header
    around it. Finding it in the frame is how a captured page is named after the
    tab that is actually showing rather than after the one the click aimed at.
    """
    dimensions = size(path)
    if not dimensions:
        return None
    width, height = dimensions
    columns = {}
    for y, line, channels in rows(path):
        if not (band[0] <= y / height <= band[1]):
            continue
        for x in range(width):
            columns.setdefault(x, []).append(
                (line[x * channels] + line[x * channels + 1] + line[x * channels + 2]) / 3)
    means = {x: sum(values) / len(values) for x, values in columns.items()}
    lit = sorted(x for x, mean in means.items() if mean > brightness)
    runs = []
    for x in lit:
        if runs and x - runs[-1][-1] <= gap:
            runs[-1].append(x)
        else:
            runs.append([x])
    runs = [run for run in runs if len(run) >= min_width]
    if not runs:
        return None
    widest = max(runs, key=len)
    return (widest[0] + widest[-1]) / 2 / width



def step_highlight(path, band=190):
    """Where the installer's step list has its lit row, as a fraction of the frame.

    The installer draws its steps in a dark panel on one side of the window, and the
    step it is on is the row whose background is lighter than the rest. Reading that
    row is how a run can say which page is on the screen: the page body changes while
    a spinner turns or a list repaints, and the run of 26 December read an 11% change
    of the whole frame as "the page advanced" while the installer was still on the
    partition page.

    The window is centred, so its right edge is the frame's width minus its left
    edge, and the step list sits inside the last few hundred pixels of it.

    Returns None when there is no lit row, which is what the progress page looks
    like: no step list at all.
    """
    import statistics

    dims = size(path)
    if not dims:
        return None
    width, height = dims
    edges = window_edges(path)
    if not edges:
        return None
    left = edges[0]
    right = width - left
    if right - left < 400:
        return None
    first, last = right - band, right - 5
    if first <= left:
        return None
    medians = {}
    for y, line, channels in rows(path):
        values = []
        for x in range(first, last, 3):
            i = x * channels
            values.append((line[i] + line[i + 1] + line[i + 2]) / 3.0)
        if values:
            medians[y] = statistics.median(values)
    inside = [y for y in medians if height * 0.25 <= y <= height * 0.72]
    if len(inside) < 40:
        return None
    background = statistics.median([medians[y] for y in inside])
    lit = sorted(y for y in inside if medians[y] >= background + 3)
    if not lit:
        return None
    runs = []
    start = previous = lit[0]
    for y in lit[1:]:
        if y > previous + 3:
            runs.append((start, previous))
            start = y
        previous = y
    runs.append((start, previous))
    start, end = max(runs, key=lambda run: run[1] - run[0])
    if end - start < 8:
        return None
    return ((start + end) / 2.0) / float(height)
