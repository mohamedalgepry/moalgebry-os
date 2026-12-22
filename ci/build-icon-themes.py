#!/usr/bin/env python3
"""Draw the Windows-shaped and Mac-shaped icon themes.

Nothing here is copied from Microsoft: every glyph is a shape this file draws,
on a tile this file draws. Windows 11 style is a rounded tile with a soft
gradient and a white glyph; Windows 10 style is a flat square tile with a white
glyph, which is the difference a person actually sees between the two.

The themes inherit Moalgebry-Clear, so every icon that is not drawn here (panel
symbols, status icons, the long tail of applications) comes from the theme this
image already ships. What is drawn is the set a person meets on the desktop and
in the Start menu.
"""
import os
import subprocess
import sys

GLYPHS = {
    # name: (colour for win11, colour for win10, path data in a 0 0 48 48 box)
    "folder": ("#F2B33D", "#C09553", "M8 14h11l4 5h17v17a3 3 0 0 1-3 3H11a3 3 0 0 1-3-3z"),
    "user-home": ("#4C8DF6", "#0F6CBD", "M24 9 8 23h5v16h22V23h5z"),
    "user-trash": ("#6B7280", "#5D6B7A", "M13 12h22l-2 27H15zM19 8h10v3H19zM20 18v15M24 18v15M28 18v15"),
    "web-browser": ("#2AA9E0", "#0F6CBD", "M24 8a16 16 0 1 0 0 32 16 16 0 0 0 0-32zm0 3c3 0 6 5 6 13s-3 13-6 13-6-5-6-13 3-13 6-13zM9 22h30M9 27h30"),
    "terminal": ("#2E3440", "#1B1B1B", "M12 17l7 7-7 7M22 31h14"),
    "text-editor": ("#3B82F6", "#0F6CBD", "M12 8h18l6 6v26H12zM30 8v6h6M17 22h14M17 28h14M17 34h9"),
    "file-manager": ("#F2B33D", "#C09553", "M7 13h12l4 5h18v18a3 3 0 0 1-3 3H10a3 3 0 0 1-3-3zM16 25h16M16 31h10"),
    "settings": ("#7A8CA3", "#4A5568", "M24 17a7 7 0 1 0 0 14 7 7 0 0 0 0-14zM21 8h6l1 5 4 2 4-3 4 4-3 4 2 4 5 1v6l-5 1-2 4 3 4-4 4-4-3-4 2-1 5h-6l-1-5-4-2-4 3-4-4 3-4-2-4-5-1v-6l5-1 2-4-3-4 4-4 4 3 4-2z"),
    "calculator": ("#4C8DF6", "#0F6CBD", "M13 8h22v32H13zM18 14h12M18 22h4M26 22h4M18 29h4M26 29h4M18 35h12"),
    "calendar": ("#E0533D", "#C4314B", "M10 12h28v28H10zM10 20h28M17 8v7M31 8v7M16 26h5M27 26h5M16 33h5M27 33h5"),
    "clock": ("#3AA0A0", "#0F6CBD", "M24 8a16 16 0 1 0 0 32 16 16 0 0 0 0-32zM24 15v10l7 5"),
    "camera": ("#6B7280", "#4A5568", "M9 17h8l3-4h8l3 4h8v22H9zM24 21a7 7 0 1 0 0 14 7 7 0 0 0 0-14z"),
    "music": ("#A855F7", "#8764B8", "M20 33a5 5 0 1 1-5-5 5 5 0 0 1 5 5zM20 33V12l16-4v21M36 29a5 5 0 1 1-5-5 5 5 0 0 1 5 5z"),
    "video": ("#E0533D", "#C4314B", "M9 14h22v20H9zM31 20l8-5v18l-8-5z"),
    "image": ("#22C55E", "#107C41", "M9 12h30v24H9zM9 30l8-8 6 6 5-5 11 9"),
    "software": ("#F2B33D", "#C09553", "M12 17h24l-3 24H15zM18 17a6 6 0 0 1 12 0"),
    "archive": ("#8B5E34", "#8B5E34", "M10 13h28v10H10zM13 23h22v17H13zM21 28h6"),
}

WIN11_TILE = '<rect x="3" y="3" width="42" height="42" rx="9" fill="url(#g)"/>'
WIN10_TILE = '<rect x="3" y="3" width="42" height="42" rx="1" fill="url(#g)"/>'
# The Mac-shaped set is a squircle rather than a rounded square: a much larger
# radius, so the corners read as curves rather than as corners with a file taken to
# them. Every glyph and every colour here is drawn by this file.
MAC_TILE = '<rect x="3" y="3" width="42" height="42" rx="13" fill="url(#g)"/>'
MAC_COLOURS = {
    "folder": "#3EA0F7",
    "user-home": "#3EA0F7",
    "user-trash": "#8E8E93",
    "web-browser": "#3EA0F7",
    "terminal": "#3A3A3C",
    "text-editor": "#3EA0F7",
    "file-manager": "#3EA0F7",
    "settings": "#8E8E93",
    "calculator": "#3EA0F7",
    "calendar": "#FF453A",
    "clock": "#40C8E0",
    "camera": "#8E8E93",
    "music": "#BF5AF2",
    "video": "#FF453A",
    "image": "#30D158",
    "software": "#FF9F0A",
    "archive": "#A2845E",
}


def svg(name, colour, tile):
    path = GLYPHS[name][2]
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="48" height="48" viewBox="0 0 48 48">
  <defs>
    <linearGradient id="g" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="{colour}" stop-opacity="0.95"/>
      <stop offset="1" stop-color="{colour}" stop-opacity="0.75"/>
    </linearGradient>
  </defs>
  {tile}
  <path d="{path}" fill="none" stroke="#ffffff" stroke-width="2.6"
        stroke-linejoin="round" stroke-linecap="round"/>
</svg>
'''


def write_theme(root, theme, style):
    apps = os.path.join(root, "usr/share/icons", theme, "scalable/apps")
    os.makedirs(apps, exist_ok=True)
    if style == "win11":
        tile = WIN11_TILE
    elif style == "win10":
        tile = WIN10_TILE
    else:
        tile = MAC_TILE
    for name, (c11, c10, _) in GLYPHS.items():
        if style == "win11":
            colour = c11
        elif style == "win10":
            colour = c10
        else:
            colour = MAC_COLOURS.get(name, c11)
        with open(os.path.join(apps, f"{name}.svg"), "w") as out:
            out.write(svg(name, colour, tile))
    with open(os.path.join(root, "usr/share/icons", theme, "index.theme"), "w") as out:
        out.write(f"""[Icon Theme]
Name={theme}
Comment=Moalgebry {theme} icon theme
Inherits=Moalgebry-Clear,Adwaita,hicolor
Directories=scalable/apps

[scalable/apps]
Size=48
Type=Scalable
Context=Applications
""")
    return len(GLYPHS)


def build(style, version="1.0.0"):
    theme = {"win11": "Moalgebry-Win11", "win10": "Moalgebry-Win10", "mac": "Moalgebry-Mac"}[style]
    pkg = {"win11": "moalgebry-icons-win11", "win10": "moalgebry-icons-win10", "mac": "moalgebry-icons-mac"}[style]
    work = subprocess.run(["mktemp", "-d"], capture_output=True, text=True).stdout.strip()
    stage = os.path.join(work, "stage")
    os.makedirs(os.path.join(stage, "DEBIAN"), exist_ok=True)
    drawn = write_theme(stage, theme, style)
    with open(os.path.join(stage, "DEBIAN/control"), "w") as out:
        out.write(f"""Package: {pkg}
Version: {version}
Architecture: all
Maintainer: Moalgebry OS maintainers
Section: x11
Priority: optional
Depends: moalgebry-icons-clear
Description: {theme} icon theme for Moalgebry
 An icon theme drawn for this image: {drawn} application icons, with everything
 else inherited from Moalgebry-Clear. No icon here belongs to Microsoft or to
 Apple; each glyph and each tile is drawn by ci/build-icon-themes.py.
""")
    out_deb = f"packages/{pkg}_{version}_all.deb"
    subprocess.run(["dpkg-deb", "--root-owner-group", "--build", stage, out_deb],
                   check=True, stdout=subprocess.DEVNULL)
    print(f"built {out_deb} with {drawn} icons")
    return out_deb


if __name__ == "__main__":
    os.chdir(sys.argv[1] if len(sys.argv) > 1 else ".")
    for style in ("win11", "win10", "mac"):
        build(style)
