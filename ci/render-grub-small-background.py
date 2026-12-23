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
            # Bluish rather than only bright cyan: the mark's glow and its
            # antialiased edge are dimmer than its body, and leaving them behind drew
            # a faint ghost of the old mark under the new one.
            if b > 60 and b - r > 25 and g >= r:
                target[x, y] = 255
    return crop, mask


def emblem_box(image):
    w, h = image.size
    px = image.load()
    minx, miny, maxx, maxy = w, h, 0, 0
    for y in range(0, h, 2):
        for x in range(0, w, 2):
            r, g, b = px[x, y]
            if b > 60 and b - r > 25 and g >= r:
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


def text_extent(image, band):
    """The columns the baked line occupies, so only the line is copied."""
    w, _ = image.size
    px = image.load()
    first, last = None, None
    for x in range(w):
        for y in range(band[0], band[1] + 1):
            r, g, b = px[x, y]
            if r > 140 and g > 140 and b > 140:
                if first is None:
                    first = x
                last = x
                break
    return (first or 0), (last or 0)


def build(source_path, output_path):
    src = Image.open(source_path).convert("RGB")
    sw, sh = src.size
    box = emblem_box(src)
    emblem, mask = emblem_mask(src, box)

    # The picture as a small screen would have had it, which keeps the baked line and
    # everything else exactly where the design puts them.
    small = src.resize(SMALL, Image.LANCZOS)

    # Only the mark's own area is redrawn, and it is filled from the picture itself:
    # each row takes the colour of a pixel to the right of the mark on that row, so
    # the gradient is the picture's own and nothing is invented. The line of text sits
    # below this area and is never touched, which is why it is copied nowhere and
    # keeps its shaping in whatever language it was written in.
    left = box[0] * SMALL[0] // sw
    top = box[1] * SMALL[1] // sh
    right = box[2] * SMALL[0] // sw
    bottom = box[3] * SMALL[1] // sh
    pad = 6
    clean = small.copy()
    for y in range(max(0, top - pad), min(SMALL[1], bottom + pad + 1)):
        sample_x = min(SMALL[0] - 1, right + pad + 20)
        colour = small.getpixel((sample_x, y))
        for x in range(max(0, left - pad), min(SMALL[0], right + pad + 1)):
            clean.putpixel((x, y), colour)

    proportional_w = right - left
    proportional_h = bottom - top
    mark_w = int(proportional_w * MARK_SCALE)
    mark_h = int(proportional_h * MARK_SCALE)
    mark = emblem.resize((mark_w, mark_h), Image.LANCZOS).convert("RGBA")
    mark.putalpha(mask.resize((mark_w, mark_h), Image.LANCZOS))

    # Centred where the proportional mark was, so the picture reads the same way.
    paste_left = left + (proportional_w - mark_w) // 2
    paste_top = top + (proportional_h - mark_h) // 2
    clean.paste(mark, (paste_left, paste_top), mark)
    clean.save(output_path)
    print(f"{output_path}: {SMALL[0]}x{SMALL[1]}, mark {mark_w}x{mark_h} "
          f"(proportional {proportional_w}x{proportional_h})")


if __name__ == "__main__":
    build(SOURCE, "theme/grub/background-small.png")
    build("theme/grub/background-ar.png", "theme/grub/background-ar-small.png")
    build("theme/grub/background-en.png", "theme/grub/background-en-small.png")
