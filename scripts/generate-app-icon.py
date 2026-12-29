#!/usr/bin/env python3
"""
Generates NotchCat's native macOS AppIcon.icns from pure code (MIT-clean, zero third-party assets).
Uses a clean transparent-background pixel-art emblem with a crisp dark pixel outline so macOS 26/27
Liquid Glass automatically frames the cat natively (zero nested double-squircle!) while remaining
crisp on macOS 15 as well.
"""

import os
import shutil
import subprocess
import sys
import tempfile
from PIL import Image, ImageDraw

ROOT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_ICNS = os.path.join(ROOT_DIR, "Resources", "AppIcon.icns")


def render_master_1024() -> Image.Image:
    S = 1024
    # Transparent background so macOS 26/27 Liquid Glass renders a single native squircle plate (zero double-box!)
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    # Official NotchCat Calico 24x21 pixel-art silhouette (100% crisp integer pixel blocks!)
    grid = [
        "........................",
        "....AA..........FF......",
        "...AXXA........FPPF.....",
        "...APPAA......FPPAF.....",
        "...AAAAAAFFFFFFFAFF.....",
        "..AAAAAAAAFFFFFFFFFF....",
        "..AAAFFFFAAFFFFFFFFF....",
        "..AAFFFFFFFFFFFFFFFF....",
        "..FFFFFFFFFFFFFFFFFF....",
        "..FFFFFFFFFFFFFFFFFF....",
        "..FFFFFFFFFFFFFFFFFF....",
        "..FFFFFFFFFFFFFFFFFF....",
        "..FFFBFFFFPPFFFFBFFF....",
        "..SFFFFFFFFFFFFFFFFS....",
        "...SFFFFFFFFFFFFFFS.....",
        "....SSFFFFFFFFFFSS......",
        ".....FFFFFFFFFFFF.......",
        "....SFFFFFFFFFFFFS......",
        "....FFSSFFFFFFSSFF......",
        "....FFFF......FFFF......",
        "........................",
    ]
    pal = {
        "F": (252, 245, 232, 255),  # Warm cream fur
        "A": (244, 152, 74, 255),   # Vivid ginger patch
        "X": (212, 112, 42, 255),   # Deep ginger stripe
        "S": (222, 200, 176, 255),  # Warm fur shade
        "P": (248, 146, 170, 255),  # Rosy pink nose / inner ear
        "B": (252, 180, 194, 255),  # Soft cheek blush
    }
    outline_col = (26, 28, 36, 255)  # Crisp retro pixel-art dark ink outline (pops brilliantly on white Liquid Glass!)

    # Tail pixels integrated so the 1px dark outline wraps the tail smoothly too
    tail_pts = {
        (18, 17): (222, 200, 176, 255),
        (19, 17): (222, 200, 176, 255),
        (20, 16): (222, 200, 176, 255),
        (21, 15): (244, 152, 74, 255),
        (21, 14): (244, 152, 74, 255),
        (20, 13): (212, 112, 42, 255),
    }

    # Collect all filled body+tail cells for automatic crisp 4-neighbor pixel outline
    filled = set()
    for ry, row in enumerate(grid):
        for cx, ch in enumerate(row):
            if ch != ".":
                filled.add((cx, ry))
    for pt in tail_pts:
        filled.add(pt)

    # 24x21 cat + 1px outline around all edges -> ~24 cols x 21 rows occupied;
    # px = 38 => 24*38 = 912px wide, 21*38 = 798px tall (bold, balanced inside macOS's native squircle!)
    px = 38
    ox = (S - 23 * px) // 2 - 8
    oy = (S - 21 * px) // 2 + 12

    def fill_cat_px(cx: int, cy: int, col):
        d.rectangle([ox + cx * px, oy + cy * px, ox + (cx + 1) * px - 1, oy + (cy + 1) * px - 1], fill=col)

    # 1. Crisp 1-pixel retro dark ink outline (4-connected around every body & tail pixel)
    outline_cells = set()
    for (cx, cy) in filled:
        for dx, dy in [(-1, 0), (1, 0), (0, -1), (0, 1)]:
            nb = (cx + dx, cy + dy)
            if nb not in filled:
                outline_cells.add(nb)
    for (cx, cy) in outline_cells:
        fill_cat_px(cx, cy, outline_col)

    # 2. Tail fill
    for (tx, ty), col in tail_pts.items():
        fill_cat_px(tx, ty, col)

    # 3. Fur fill
    for ry, row in enumerate(grid):
        for cx, ch in enumerate(row):
            if ch in pal:
                fill_cat_px(cx, ry, pal[ch])

    # 4. Crisp dark cheek whisker tufts (1px clean)
    for (wx, wy) in [(0, 11), (1, 11), (0, 13), (1, 13), (20, 11), (21, 11)]:
        fill_cat_px(wx, wy, outline_col)

    # 5. 8x8 sub-pixel pure pixel jewel eyes (cols 5..8 & 13..16, rows 8..11 -> 152x152px each!)
    sub = px // 2  # 19px exact integer sub-pixel!
    sclera = [
        ".EEEEEE.",
        "EEEEEEEE",
        "EEEEEEEE",
        "EEEEEEEE",
        "EEEEEEEE",
        "EEEEEEEE",
        "EEEEEEEE",
        ".EEEEEE.",
    ]
    iris_grid = [
        ".IIII.",
        "IIPPII",
        "IPPPPI",
        "IPPPPI",
        "IIPPII",
        ".LLLL.",
    ]
    eye_colors = {
        "E": (255, 255, 255, 255),
        "I": (48, 132, 246, 255),   # Bright sapphire jewel blue iris
        "L": (118, 192, 255, 255),  # Luminous lower sky-blue iris catchlight
        "P": (18, 22, 36, 255),     # Deep crisp pixel pupil
    }
    for eye_col in (5, 13):
        ex0 = ox + eye_col * px
        ey0 = oy + 8 * px
        # Subtle 1-subpixel soft shadow line along top of eye for jewel depth
        for ry, row in enumerate(sclera):
            for cx, ch in enumerate(row):
                if ch == "E":
                    col = (232, 236, 244, 255) if ry == 0 else eye_colors["E"]
                    d.rectangle([ex0 + cx * sub, ey0 + ry * sub, ex0 + (cx + 1) * sub - 1, ey0 + (ry + 1) * sub - 1], fill=col)
        for ry, row in enumerate(iris_grid):
            for cx, ch in enumerate(row):
                if ch in eye_colors:
                    ix = ex0 + (cx + 1) * sub
                    iy = ey0 + (ry + 1) * sub
                    d.rectangle([ix, iy, ix + sub - 1, iy + sub - 1], fill=eye_colors[ch])
        # Double crisp white pixel catchlights!
        d.rectangle([ex0 + 2 * sub, ey0 + 2 * sub, ex0 + 4 * sub - 1, ey0 + 4 * sub - 1], fill=(255, 255, 255, 255))
        d.rectangle([ex0 + 5 * sub, ey0 + 5 * sub, ex0 + 6 * sub - 1, ey0 + 6 * sub - 1], fill=(255, 255, 255, 235))

    # 6. Cozy classic `ω` cat smile under nose (cols 10..11, row 13)
    mouth_col = (94, 62, 56, 255)
    for (mx, my) in [(8, 13), (10, 13), (11, 13), (13, 13), (9, 14), (12, 14)]:
        fill_cat_px(mx, my, mouth_col)

    # 7. Subtle playful pixel traffic-light dot trio tucked neatly centered above the cat's head (echoing the notch!)
    dot_y = oy - px // 2 - 14
    dot_r = 18
    dot_specs = [
        (S // 2 - 64, (255, 72, 82, 255)),
        (S // 2,      (250, 192, 42, 255)),
        (S // 2 + 64, (44, 214, 118, 255)),
    ]
    for cx_d, col in dot_specs:
        # Crisp octagonal pixel orb with dark pixel rim
        d.rectangle([cx_d - dot_r - 4, dot_y - dot_r + 6, cx_d + dot_r + 4, dot_y + dot_r - 6], fill=outline_col)
        d.rectangle([cx_d - dot_r + 6, dot_y - dot_r - 4, cx_d + dot_r - 6, dot_y + dot_r + 4], fill=outline_col)
        d.rectangle([cx_d - dot_r,     dot_y - dot_r,     cx_d + dot_r,     dot_y + dot_r],     fill=outline_col)
        d.rectangle([cx_d - dot_r + 2, dot_y - dot_r + 8, cx_d + dot_r - 2, dot_y + dot_r - 8], fill=col)
        d.rectangle([cx_d - dot_r + 8, dot_y - dot_r + 2, cx_d + dot_r - 8, dot_y + dot_r - 2], fill=col)
        d.rectangle([cx_d - dot_r + 5, dot_y - dot_r + 5, cx_d + dot_r - 5, dot_y + dot_r - 5], fill=col)
        d.rectangle([cx_d - dot_r + 8, dot_y - dot_r + 7, cx_d - dot_r + 15, dot_y - dot_r + 13], fill=(255, 255, 255, 220))

    return img


def main():
    master = render_master_1024()

    if len(sys.argv) > 1:
        preview_path = sys.argv[1]
        master.save(preview_path)
        print(f"Saved preview PNG: {preview_path}")

    tmp_dir = tempfile.mkdtemp(prefix="notchcat_icon_")
    iconset_dir = os.path.join(tmp_dir, "AppIcon.iconset")
    os.makedirs(iconset_dir, exist_ok=True)
    try:
        sizes = [
            ("icon_16x16.png", 16),
            ("icon_16x16@2x.png", 32),
            ("icon_32x32.png", 32),
            ("icon_32x32@2x.png", 64),
            ("icon_128x128.png", 128),
            ("icon_128x128@2x.png", 256),
            ("icon_256x256.png", 256),
            ("icon_256x256@2x.png", 512),
            ("icon_512x512.png", 512),
            ("icon_512x512@2x.png", 1024),
        ]
        for filename, sz in sizes:
            resized = master if sz == 1024 else master.resize((sz, sz), Image.Resampling.LANCZOS)
            resized.save(os.path.join(iconset_dir, filename))

        os.makedirs(os.path.dirname(OUT_ICNS), exist_ok=True)
        subprocess.run(["iconutil", "-c", "icns", iconset_dir, "-o", OUT_ICNS], check=True)
        print(f"Generated {OUT_ICNS} ({os.path.getsize(OUT_ICNS)} bytes)")
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)


if __name__ == "__main__":
    main()
