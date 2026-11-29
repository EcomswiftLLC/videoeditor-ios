"""Draws the Montara app icon ("Night Cut", see design/icon/philosophy.md).

The mark: two staggered clip ribbons, iris and pearl, that rise and fall as two peaks and together read as an M (and a
mountain ridge, "Montara"). A champagne playhead with a diamond cap stands in the valley; where it crosses the pearl
ribbon the ribbon is split, an edit made visible. Indigo night ground. Legible down to 29 px.

Run: python tools/make_icon.py
Writes AppIcon-1024.png (RGB, no alpha), AppIcon-1024-dark.png and AppIcon-1024-tinted.png into the asset catalog,
plus design/icon/preview.png (contact sheet at several sizes) and design/icon/mark-1024.png (the mark on transparency,
for the website and store slides). Needs Pillow and numpy.
"""
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "Sources/Resources/Assets.xcassets/AppIcon.appiconset"
PREVIEW = ROOT / "design/icon"

S = 3072          # supersampled canvas
FINAL = 1024
K = S / 1024      # design units are 1024-based

INK = np.array((14, 15, 28), np.float32)          # #0E0F1C
DEEP = np.array((23, 25, 41), np.float32)         # #171929
RAISED = np.array((40, 43, 72), np.float32)       # lifted #22253A
IRIS_TOP = np.array((205, 196, 255), np.float32)
IRIS_BOT = np.array((150, 132, 246), np.float32)  # around iris #B4A6FF
PEARL_TOP = np.array((246, 245, 252), np.float32)  # #F2F1FA
PEARL_BOT = np.array((200, 198, 224), np.float32)
CHAMPAGNE = np.array((244, 217, 168), np.float32)  # #F4D9A8

# Geometry in 1024 units. Ribbon A (iris): up to the tall peak and down into the valley.
# Ribbon B (pearl): staggered right and lower, up to the second peak and down.
W_RIB = 118
A = [(200, 760), (392, 300), (521, 626)]   # right leg ends on B's centre line, tucked under it
B = [(452, 760), (648, 400), (824, 760)]
PLAY_X = 556
PLAY_TOP, PLAY_BOT = 196, 860
PLAY_W = 22
GAP = 16          # ink hairline that separates overlapping parts


def P(pts):
    return [(x * K, y * K) for x, y in pts]


def stroke_mask(pts, width):
    m = Image.new("L", (S, S), 0)
    d = ImageDraw.Draw(m)
    pp = P(pts)
    w = int(width * K)
    d.line(pp, fill=255, width=w, joint="curve")
    r = w / 2
    for x, y in (pp[0], pp[-1]):
        d.ellipse([x - r, y - r, x + r, y + r], fill=255)
    # round the apex: the joint="curve" keeps it soft; add a disc for a smooth top
    x, y = pp[1]
    d.ellipse([x - r, y - r, x + r, y + r], fill=255)
    return np.asarray(m, np.float32) / 255


def playhead_mask(grow):
    """The playhead: a vertical line with a diamond cap. `grow` widens it (design units) for the ink halo."""
    m = Image.new("L", (S, S), 0)
    d = ImageDraw.Draw(m)
    x = PLAY_X * K
    w = (PLAY_W + 2 * grow) * K
    d.rounded_rectangle([x - w / 2, (PLAY_TOP + 40 - grow) * K, x + w / 2, (PLAY_BOT + grow) * K], radius=w / 2, fill=255)
    cap = (34 + grow * 1.41) * K
    cy = (PLAY_TOP + 34) * K
    d.polygon([(x, cy - cap), (x + cap, cy), (x, cy + cap), (x - cap, cy)], fill=255)
    return np.asarray(m, np.float32) / 255


def background(variant):
    yy, xx = np.mgrid[0:S, 0:S].astype(np.float32) / S
    if variant == "tinted":
        return np.zeros((S, S, 3), np.float32)
    if variant == "dark":
        inner, outer = DEEP, np.array((6, 7, 14), np.float32)
    else:
        inner, outer = RAISED, INK
    d = np.sqrt((xx - 0.5) ** 2 + ((yy - 0.30) * 1.05) ** 2)
    k = np.clip(1 - d / 0.85, 0, 1) ** 1.8
    arr = outer + (inner - outer) * k[..., None]
    # a faint iris breath behind the peaks, so the mark sits in air
    g = np.exp(-(((xx - 0.5) / 0.30) ** 2 + ((yy - 0.52) / 0.22) ** 2))
    arr += (IRIS_BOT - arr) * (g * (0.10 if variant == "light" else 0.06))[..., None]
    return arr


def vertical(top, bot, y0, y1):
    yy = np.linspace(0, 1, S, dtype=np.float32)[:, None]
    t = np.clip((yy - y0 / 1024) / ((y1 - y0) / 1024), 0, 1)
    col = top + (bot - top) * t[..., None]
    return np.broadcast_to(col, (S, S, 3))


def put(canvas, mask, color):
    canvas[:] = canvas * (1 - mask[..., None]) + color * mask[..., None]


def compose(variant):
    mono = variant == "tinted"
    canvas = background(variant)
    ground = INK if variant == "light" else np.array((6, 7, 14), np.float32)
    if mono:
        ground = np.zeros(3, np.float32)

    a = stroke_mask(A, W_RIB)
    b = stroke_mask(B, W_RIB)
    b_gap = stroke_mask(B, W_RIB + 2 * GAP)
    play_m = playhead_mask(0)
    play_halo = playhead_mask(GAP)

    # soft shadow under the ribbons for depth
    shadow = np.asarray(Image.fromarray((np.maximum(a, b) * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(10 * K)),
                        np.float32) / 255
    if not mono:
        canvas[:] = canvas * (1 - 0.45 * np.roll(shadow, int(18 * K), axis=0)[..., None])

    iris = vertical(IRIS_TOP, IRIS_BOT, 300, 760)
    pearl = vertical(PEARL_TOP, PEARL_BOT, 400, 760)
    champ = np.broadcast_to(CHAMPAGNE, (S, S, 3))
    if mono:
        iris = np.broadcast_to(np.array((150, 150, 150), np.float32), (S, S, 3))
        pearl = np.broadcast_to(np.array((235, 235, 235), np.float32), (S, S, 3))
        champ = np.broadcast_to(np.array((255, 255, 255), np.float32), (S, S, 3))

    put(canvas, a, iris)
    # pearl ribbon over the iris one, separated by an ink hairline
    put(canvas, np.clip(b_gap - b, 0, 1) * a, ground)
    put(canvas, b, pearl)
    # the playhead splits what it crosses: an ink halo, then the champagne line
    put(canvas, np.clip(play_halo - play_m, 0, 1) * np.maximum(a, b), ground)
    put(canvas, play_m, champ)

    img = Image.fromarray(np.clip(canvas, 0, 255).astype(np.uint8), "RGB")
    return img.resize((FINAL, FINAL), Image.LANCZOS)


def mark_png():
    """The mark alone on transparency (light variant colours), for web and slides."""
    rgb = compose("light")
    a = stroke_mask(A, W_RIB + 4)
    b = stroke_mask(B, W_RIB + 4)
    alpha = np.maximum(np.maximum(a, b), playhead_mask(2))
    al = Image.fromarray((alpha * 255).astype(np.uint8)).resize((FINAL, FINAL), Image.LANCZOS)
    out = rgb.convert("RGBA")
    out.putalpha(al)
    return out


def preview(icons):
    PREVIEW.mkdir(parents=True, exist_ok=True)
    sizes = [180, 120, 80, 60, 40, 29]
    sheet = Image.new("RGB", (1100, 620), (232, 232, 238))
    x = 30
    for name, im in icons.items():
        big = im.resize((320, 320), Image.LANCZOS)
        mask = Image.new("L", (320, 320), 0)
        ImageDraw.Draw(mask).rounded_rectangle([0, 0, 319, 319], 72, fill=255)
        sheet.paste(big, (x, 30), mask)
        sx, yy = x, 380
        for s in sizes:
            if sx + s > x + 330:
                break
            sm = im.resize((s, s), Image.LANCZOS)
            mk = Image.new("L", (s, s), 0)
            ImageDraw.Draw(mk).rounded_rectangle([0, 0, s - 1, s - 1], int(s * 0.2237), fill=255)
            sheet.paste(sm, (sx, yy), mk)
            sx += s + 14
        x += 360
    sheet.save(PREVIEW / "preview.png")


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    icons = {}
    for variant, fname in (("light", "AppIcon-1024.png"), ("dark", "AppIcon-1024-dark.png"), ("tinted", "AppIcon-1024-tinted.png")):
        im = compose(variant)
        im.save(OUT / fname, optimize=True)
        icons[variant] = im
        print("wrote", OUT / fname, im.mode, im.size)
    preview(icons)
    mark_png().save(PREVIEW / "mark-1024.png", optimize=True)
    print("wrote", PREVIEW / "preview.png", "and mark-1024.png")


if __name__ == "__main__":
    main()
