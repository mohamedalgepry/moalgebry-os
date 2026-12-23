#!/usr/bin/env python3
"""Draw the small-screen boot backgrounds from the ones the theme already uses.

A boot background is a picture with the mark and one line of text baked into it, so a
screen that gets the picture scaled down gets a mark scaled down with it. On a
1024x768 screen the mark then reads small while the menu's own text stays at its
fixed size and reads large - the opposite of what a small screen needs.

This rebuilds the picture instead of editing it: the same gradient, the same mark and
the same baked line, laid out again at the small size with the mark deliberately
smaller than proportion would make it. Nothing new is invented - the gradient is
sampled from the theme's own picture, the mark is cut from it, and the line is copied
from the picture that already carries it, in each language, so Arabic stays shaped.
"""
from PIL import Image, ImageFilter

SOURCE = "theme/grub/background.png"
SMALL = (1024, 768)
# How much of its proportional size the mark keeps on a small screen.
MARK_SCALE = 0.72


def emblem_mask(image, box):
    """The mark's own pixels: strongly cyan, and nothing else in the picture is."""
    crop = image.crop((box[0], box[1], box[2] + 1, box[3] + 1))
    mask = Image.new("L", crop.size, 0)
    source, target = crop.load(), mask.load()
    for y in range(crop.size[1]):
        for x in range(crop.size[0]):
            r, g, b = source[x, y][:3]
            if b > 120 and g > 100 and r < 90:
                target[x, y] = 255
    return crop, mask


def emblem_box(image):
    w, h = image.size
    px = image.load()
    minx, miny, maxx, maxy = w, h, 0, 0
    for y in range(0, h, 2):
        for x in range(0, w, 2):
            r, g, b = px[x, y]
            if b > 120 and g > 100 and r < 90:
                minx, miny = min(minx, x), min(miny, y)
                maxx, maxy = max(maxx, x), max(maxy, y)
    return minx, miny, maxx, maxy


def text_band(image, box):
    """Where the baked instruction line sits: light grey, below the mark's centre."""
    w, h = image.size
    px = image.load()
    rows = []
    for y in range(0, h):
        light = 0
        for x in range(0, int(w * 0.5), 2):
            r, g, b = px[x, y]
            if r > 140 and g > 140 and b > 140:
                light += 1
        if light > 5:
            rows.append(y)
    if not rows:
        return None
    return rows[0], rows[-1]


def build(source_path, output_path):
    src = Image.open(source_path).convert("RGB")
    sw, sh = src.size
    box = emblem_box(src)
    emblem, mask = emblem_mask(src, box)

    # The gradient, taken from a column the picture has nothing in, and stretched to
    # the small height. The picture's own colours, resampled - not a new gradient.
    column = src.crop((2, 0, 6, sh)).resize((SMALL[0], SMALL[1]), Image.BICUBIC)

    mark_w = int((box[2] - box[0] + 1) * SMALL[0] // sw * MARK_SCALE)
    mark_h = int((box[3] - box[1] + 1) * SMALL[1] // sh * MARK_SCALE)
    mark = emblem.resize((mark_w, mark_h), Image.LANCZOS)
    mark_mask = mask.resize((mark_w, mark_h), Image.LANCZOS)
    mark = mark.convert("RGBA")
    mark.putalpha(mark_mask)

    left = box[0] * SMALL[0] // sw
    top = box[1] * SMALL[1] // sh
    # Centred where the proportional mark would have been, so the picture reads the
    # same way rather than the mark drifting to a corner.
    left += ((box[2] - box[0] + 1) * SMALL[0] // sw - mark_w) // 2
    top += ((box[3] - box[1] + 1) * SMALL[1] // sh - mark_h) // 2
    column.paste(mark, (left, top), mark)

    band = text_band(src, box)
    if band:
        # The line, copied from the picture rather than redrawn: it is baked in for a
        # reason (GRUB does not run the bidirectional algorithm for theme text), and
        # copying it keeps the shaping of the language it is written in.
        strip = src.crop((0, band[0] - 4, sw, band[1] + 4))
        strip = strip.resize((SMALL[0], max(1, int(strip.size[1] * SMALL[1] / sh))), Image.LANCZOS)
        strip_top = band[0] * SMALL[1] // sh - 4
        column.paste(strip, (0, strip_top))
    column.save(output_path)
    print(f"{output_path}: {SMALL[0]}x{SMALL[1]}, mark {mark_w}x{mark_h}")


if __name__ == "__main__":
    build(SOURCE, "theme/grub/background-small.png")
    build("theme/grub/background-ar.png", "theme/grub/background-ar-small.png")
    build("theme/grub/background-en.png", "theme/grub/background-en-small.png")
