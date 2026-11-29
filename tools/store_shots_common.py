"""Shared layout code for the Montara App Store screenshot scripts (make_store_shots.py, make_store_shots_ipad.py).

Every store slide is a REAL in-app capture (CI artifacts `store-iphone` and `store-ipad`, produced by the UI tests with
the names in .github/workflows/ios.yml STORE_SHOTS) placed on the ink background under a short headline. Nothing in a
slide is drawn UI: if a capture is missing, the slide is skipped and reported, never invented.

Capture names: editor timeline pip text color transitions captions audio export home.

Copy rules: describe only features that ship (docs/ENGINE-API.md, Sources/Model); 4K and captions are qualified
("where your device supports it"); no ratings, no competitor names, no "AI".
Typeface: Bricolage Grotesque SemiBold (Sources/Resources/Fonts, SIL Open Font License 1.1).
Palette (docs/DESIGN.md): ink #0E0F1C, deep #171929, pearl #F2F1FA, mist #A9ABC6, iris #B4A6FF, champagne #F4D9A8 (time
only: here the playhead mark beside each capture).
"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
ICON = ROOT / "Sources/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
FONT = ROOT / "Sources/Resources/Fonts/BricolageGrotesque-SemiBold.ttf"

INK = (14, 15, 28)
DEEP = (23, 25, 41)
PEARL = (242, 241, 250)
MIST = (169, 171, 198)
IRIS = (180, 166, 255)
CHAMPAGNE = (244, 217, 168)

# (capture name, headline, supporting line), in slide order.
SLIDES = [
    ("editor", "Edit on a real timeline", "Video, overlays, text and audio, each on its own lane."),
    ("timeline", "Split, trim and arrange", "Undo any step and move through your edit frame by frame."),
    ("pip", "Picture in picture, keyframed", "Move, scale, rotate and fade any layer over time."),
    ("text", "Titles that move", "Open-licence fonts with entrance and exit animations."),
    ("color", "Colour, looks and LUTs", "Original looks, fine adjustments and your own .cube files."),
    ("transitions", "Smooth transitions", "Dissolves, slides, wipes, zooms and more between clips."),
    ("captions", "Captions from your speech", "Made on your device, for languages it supports."),
    ("audio", "Music, voiceover, beats", "Record a voiceover and cut on the beat markers."),
    ("export", "Export up to 4K, no watermark", "4K where your device supports it. One short ad per export."),
    ("home", "Your projects, autosaved", "Free, no account, and your videos stay on your device."),
]

# Captures whose bottom edge carries pinned controls are shown whole instead of bleeding off the slide.
FIT_SLIDES = {"export"}
BRAND_SLIDES = {"home"}


def font(size):
    try:
        return ImageFont.truetype(str(FONT), size)
    except OSError:
        for n in ("seguisb.ttf", "DejaVuSans-Bold.ttf"):
            for base in ("C:/Windows/Fonts/", "/usr/share/fonts/truetype/dejavu/"):
                if Path(base + n).exists():
                    return ImageFont.truetype(base + n, size)
        return ImageFont.load_default()


def background(W, H):
    """Indigo night lit softly from the upper left, with a faint iris breath behind the capture."""
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    t = (yy / H)[..., None]
    base = np.array((26, 28, 50), np.float32) * (1 - t) + np.array(INK, np.float32) * t
    d = np.sqrt(((xx - W * 0.2) / W) ** 2 + ((yy - H * 0.02) / H) ** 2)
    base += np.exp(-(d / 0.6) ** 2)[..., None] * (np.array((44, 46, 82), np.float32) - base) * 0.6
    haze = np.exp(-(((xx - W / 2) / (W * 0.5)) ** 2 + ((yy - H * 0.66) / (H * 0.3)) ** 2))[..., None]
    base += haze * (np.array(IRIS, np.float32) - base) * 0.07
    base += np.random.default_rng(3).normal(0, 1.1, base.shape[:2])[..., None]
    return Image.fromarray(np.clip(base, 0, 255).astype(np.uint8), "RGB")


def rounded(im, radius, top_only=False):
    mask = Image.new("L", im.size, 0)
    box = [0, 0, im.width - 1, (im.height + radius) if top_only else (im.height - 1)]
    ImageDraw.Draw(mask).rounded_rectangle(box, radius, fill=255)
    out = im.convert("RGBA")
    out.putalpha(mask)
    return out


def wrap_text(draw, text, fnt, max_w):
    """Greedy wrap, then rebalance two-line results so no line is a lone word."""
    words, lines, cur = text.split(), [], ""
    for w in words:
        trial = (cur + " " + w).strip()
        if draw.textlength(trial, font=fnt) <= max_w:
            cur = trial
        else:
            lines.append(cur)
            cur = w
    if cur:
        lines.append(cur)
    if len(lines) == 2:
        best = None
        for i in range(1, len(words)):
            a, b = " ".join(words[:i]), " ".join(words[i:])
            w = max(draw.textlength(a, font=fnt), draw.textlength(b, font=fnt))
            if w <= max_w and (best is None or w < best[0]):
                best = (w, [a, b])
        if best:
            lines = best[1]
    return lines


def playhead(d, x, top, bottom, w, cap, col):
    """The brand's time mark: a champagne line with a diamond cap."""
    d.rounded_rectangle([x - w / 2, top + cap, x + w / 2, bottom], w / 2, fill=col)
    d.polygon([(x, top), (x + cap, top + cap), (x, top + 2 * cap), (x - cap, top + cap)], fill=col)


def make_slide(W, H, shot_path, headline, caption, opts, brand=False, fit=False):
    canvas = background(W, H)
    d = ImageDraw.Draw(canvas)
    head_f, sub_f = font(opts["head"]), font(opts["sub"])
    y = opts["top"]
    if brand:
        ic = Image.open(ICON).convert("RGB").resize((opts["icon"], opts["icon"]), Image.LANCZOS)
        r = rounded(ic, int(ic.width * 0.2237))
        canvas.paste(r, ((W - ic.width) // 2, y), r)
        y += ic.height + opts["gap"]
    for line in wrap_text(d, headline, head_f, W * 0.86):
        d.text((W / 2, y), line, font=head_f, fill=PEARL, anchor="ma")
        y += int(opts["head"] * 1.06)
    y += int(opts["head"] * 0.2)
    for sl in wrap_text(d, caption, sub_f, W * 0.82):
        d.text((W / 2, y), sl, font=sub_f, fill=MIST, anchor="ma")
        y += int(opts["sub"] * 1.34)

    shot = Image.open(shot_path).convert("RGB")
    top = max(y + opts["shot_gap"], opts["min_shot_top"])
    if fit:
        sh = H - top - opts["fit_margin"]
        sw = int(sh * shot.width / shot.height)
        if sw > opts["shot_w"]:
            sw = opts["shot_w"]
            sh = int(sw * shot.height / shot.width)
        shot = shot.resize((sw, sh), Image.LANCZOS)
        framed = rounded(shot, opts["radius"])
        bottom = top + sh
    else:
        sw = opts["shot_w"]
        shot = shot.resize((sw, round(shot.height * sw / shot.width)), Image.LANCZOS)
        shot = shot.crop((0, 0, sw, min(shot.height, H - top)))
        framed = rounded(shot, opts["radius"], top_only=True)
        bottom = H + 40
    x = (W - sw) // 2
    shadow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle([x, top + 24, x + sw, bottom + 40], opts["radius"], fill=(0, 0, 0, 175))
    shadow = shadow.filter(ImageFilter.GaussianBlur(opts["radius"] * 0.45))
    canvas.paste(shadow, (0, 0), shadow)
    rim = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(rim).rounded_rectangle([x - 3, top - 3, x + sw + 2, bottom + (opts["radius"] if not fit else 2)],
                                          opts["radius"] + 3, outline=PEARL + (54,), width=3)
    canvas.paste(rim, (0, 0), rim)
    canvas.paste(framed, (x, top), framed)
    # the champagne playhead beside the capture's upper-right corner
    px = x + sw + opts["mark_off"]
    if px + opts["mark_cap"] < W - 8:
        playhead(ImageDraw.Draw(canvas), px, top - opts["mark_cap"], top + opts["mark_len"], opts["mark_w"], opts["mark_cap"], CHAMPAGNE)
    return canvas


def run(argv, W, H, opts, ratio_name):
    if len(argv) < 3:
        sys.exit(f"Usage: python {Path(argv[0]).name} <folder-with-CI-pngs> <output-folder>\n"
                 f"Writes {W}x{H} {ratio_name} slides. Missing captures are skipped, never invented.")
    src, dst = Path(argv[1]), Path(argv[2])
    dst.mkdir(parents=True, exist_ok=True)
    wrote, missing, n = [], [], 0
    for name, headline, caption in SLIDES:
        shot_path = src / f"{name}.png"
        if not shot_path.exists():
            missing.append(name)
            continue
        n += 1
        slide = make_slide(W, H, shot_path, headline, caption, opts, brand=name in BRAND_SLIDES, fit=name in FIT_SLIDES)
        out = dst / f"{n:02d}-{name}.png"
        slide.convert("RGB").save(out, optimize=True)
        wrote.append(out.name)
        print("wrote", out)
    for name in missing:
        print("missing capture, slide skipped:", name)
    print(f"{len(wrote)} slides written, {len(missing)} skipped")
