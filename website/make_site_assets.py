"""Makes the Montara website assets from the app's own icon and bundled sample media.

  python tools/make_icon.py && python website/make_site_assets.py && python website/build_site.py

Writes into website/montara/assets/:
  icon-512.png, icon-192.png, apple-touch-icon.png, favicon-32.png, favicon.svg, mark.png
  og-image.png (1200x630)
  sample-reel.mp4 + sample-reel.jpg: the bundled sample clips and one sample photo played in the order the sample
      project uses them, plain cuts, no edits (the page says so)
  strip-<n>.jpg: filmstrip frames of each segment, for the timeline in the hero
  timeline.json: segment lengths, waveform peaks of the bundled music bed and its beat times
Needs ffmpeg/ffprobe, numpy and Pillow.
"""
import json
import subprocess
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "website/montara/assets"
SAMPLES = ROOT / "Sources/Resources/Samples"
ICON = ROOT / "Sources/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
MARK = ROOT / "design/icon/mark-1024.png"
FONT = ROOT / "Sources/Resources/Fonts/BricolageGrotesque-SemiBold.ttf"

INK = (14, 15, 28)
PEARL = (242, 241, 250)
MIST = (169, 171, 198)
IRIS = (180, 166, 255)
CHAMPAGNE = (244, 217, 168)

# Same order and lengths as SampleProject.populate: clip, clip, photo, clip, clip (about 3.2 s each, photo 2.5 s).
SEGMENTS = [
    ("city-night.mp4", 0.5, 3.2, "City lights"),
    ("golden-field.mp4", 0.5, 3.2, "Golden hour"),
    ("desert-dunes.jpg", 0, 2.5, "Dunes"),
    ("ocean-aerial.mp4", 0.5, 3.2, "Open water"),
    ("mountain-clouds.mp4", 0.5, 3.2, "Above the clouds"),
]
MUSIC = "night-edit-100bpm.m4a"
BPM = 100


def run(cmd):
    subprocess.run(cmd, check=True, capture_output=True)


def rounded(im, r):
    m = Image.new("L", im.size, 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, im.width - 1, im.height - 1], r, fill=255)
    out = im.convert("RGBA")
    out.putalpha(m)
    return out


def icons():
    ic = Image.open(ICON).convert("RGB")
    for size, name in ((512, "icon-512.png"), (192, "icon-192.png"), (180, "apple-touch-icon.png"), (32, "favicon-32.png")):
        ic.resize((size, size), Image.LANCZOS).save(OUT / name, optimize=True)
    Image.open(MARK).resize((256, 256), Image.LANCZOS).save(OUT / "mark.png", optimize=True)
    # favicon.svg: the mark in vector form, same geometry as tools/make_icon.py (1024 units)
    svg = """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">
<rect width="1024" height="1024" rx="230" fill="#0E0F1C"/>
<defs><linearGradient id="i" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#CDC4FF"/><stop offset="1" stop-color="#9684F6"/></linearGradient>
<linearGradient id="p" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#F6F5FC"/><stop offset="1" stop-color="#C8C6E0"/></linearGradient></defs>
<polyline points="200,760 392,300 521,626" fill="none" stroke="url(#i)" stroke-width="118" stroke-linecap="round" stroke-linejoin="round"/>
<polyline points="452,760 648,400 824,760" fill="none" stroke="#0E0F1C" stroke-width="150" stroke-linecap="round" stroke-linejoin="round"/>
<polyline points="452,760 648,400 824,760" fill="none" stroke="url(#p)" stroke-width="118" stroke-linecap="round" stroke-linejoin="round"/>
<rect x="533" y="220" width="46" height="656" rx="23" fill="#0E0F1C"/>
<rect x="545" y="236" width="22" height="624" rx="11" fill="#F4D9A8"/>
<path d="M556 196 L590 230 L556 264 L522 230 Z" fill="#F4D9A8"/>
</svg>
"""
    (OUT / "favicon.svg").write_text(svg, encoding="utf-8")


def reel():
    """The sample clips in sample-project order, plain cuts, 540x960, no audio."""
    parts, inputs = [], []
    for i, (f, start, dur, _) in enumerate(SEGMENTS):
        src = SAMPLES / f
        if f.endswith(".jpg"):
            inputs += ["-loop", "1", "-t", str(dur), "-i", str(src)]
        else:
            inputs += ["-ss", str(start), "-t", str(dur), "-i", str(src)]
        parts.append(f"[{i}:v]scale=540:960:force_original_aspect_ratio=increase,crop=540:960,fps=30,setsar=1,format=yuv420p[v{i}]")
    chain = ";".join(parts) + ";" + "".join(f"[v{i}]" for i in range(len(SEGMENTS))) + f"concat=n={len(SEGMENTS)}:v=1:a=0[out]"
    run(["ffmpeg", "-v", "error", "-y", *inputs, "-filter_complex", chain, "-map", "[out]", "-an", "-c:v", "libx264",
         "-preset", "slow", "-crf", "31", "-movflags", "+faststart", str(OUT / "sample-reel.mp4")])
    run(["ffmpeg", "-v", "error", "-y", "-ss", "1.2", "-i", str(OUT / "sample-reel.mp4"), "-frames:v", "1", "-q:v", "4",
         str(OUT / "sample-reel.jpg")])


def strips():
    for i, (f, start, dur, _) in enumerate(SEGMENTS):
        frames = []
        for k in range(4):
            tmp = OUT / f"_f{k}.jpg"
            if f.endswith(".jpg"):
                im = Image.open(SAMPLES / f).convert("RGB")
            else:
                run(["ffmpeg", "-v", "error", "-y", "-ss", str(start + dur * (k + 0.5) / 4), "-i", str(SAMPLES / f),
                     "-frames:v", "1", str(tmp)])
                im = Image.open(tmp).convert("RGB")
                tmp.unlink()
            im = im.resize((108, 192), Image.LANCZOS) if im.width / im.height > 0.5 else im.resize((108, int(108 * im.height / im.width)), Image.LANCZOS).crop((0, 0, 108, 192))
            frames.append(im)
        strip = Image.new("RGB", (108 * 4, 192))
        for k, fr in enumerate(frames):
            strip.paste(fr, (k * 108, 0))
        strip.save(OUT / f"strip-{i}.jpg", quality=72, optimize=True, progressive=True)


def timeline():
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", str(SAMPLES / MUSIC), "-ac", "1", "-ar", "8000", "-f", "s16le", "-"],
                         check=True, capture_output=True).stdout
    pcm = np.frombuffer(raw, "<i2").astype(np.float32) / 32768
    total = sum(d for _, _, d, _ in SEGMENTS)
    n = 220
    pcm = pcm[: int(total * 8000)]
    peaks = [float(np.abs(c).max()) for c in np.array_split(pcm, n)]
    m = max(peaks) or 1
    beats = [round(i * 60 / BPM, 3) for i in range(int(total * BPM / 60) + 1)]
    data = dict(total=total, segments=[dict(title=t, length=d, strip=f"strip-{i}.jpg", photo=f.endswith(".jpg"))
                                       for i, (f, _, d, t) in enumerate(SEGMENTS)],
                peaks=[round(p / m, 3) for p in peaks], beats=beats)
    (OUT / "timeline.json").write_text(json.dumps(data), encoding="utf-8")
    return data


def og():
    W, H = 1200, 630
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    d = np.sqrt(((xx - W * 0.3) / W) ** 2 + ((yy - H * 0.2) / H) ** 2)
    base = np.array(INK, np.float32) + (np.array((40, 43, 72), np.float32) - np.array(INK, np.float32)) * np.clip(1 - d / 0.8, 0, 1)[..., None] ** 1.6
    img = Image.fromarray(np.clip(base, 0, 255).astype(np.uint8), "RGB")
    dr = ImageDraw.Draw(img)
    ic = rounded(Image.open(ICON).convert("RGB").resize((132, 132), Image.LANCZOS), 30)
    img.paste(ic, (80, 92), ic)
    big = ImageFont.truetype(str(FONT), 92)
    mid = ImageFont.truetype(str(FONT), 32)
    dr.text((80, 262), "Montara", font=big, fill=PEARL)
    dr.text((80, 378), "Video editor, compressor and converter", font=mid, fill=MIST)
    dr.text((80, 422), "No watermark. Edits stay on your device.", font=mid, fill=MIST)
    # right side: three sample frames as clip tiles, a champagne playhead through them
    x0 = 812
    for i, k in enumerate((0, 1, 3)):
        st = Image.open(OUT / f"strip-{k}.jpg").crop((108, 0, 216, 192)).resize((112, 199), Image.LANCZOS)
        t = rounded(st, 16)
        img.paste(t, (x0 + i * 124, 196 + (i % 2) * 36), t)
    px = x0 + 112 + 6
    dr.rounded_rectangle([px - 4, 168, px + 4, 470], 4, fill=CHAMPAGNE)
    dr.polygon([(px, 150), (px + 14, 164), (px, 178), (px - 14, 164)], fill=CHAMPAGNE)
    img.save(OUT / "og-image.png", optimize=True)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    icons()
    reel()
    strips()
    data = timeline()
    og()
    print("assets written; reel", round(data["total"], 1), "s;", (OUT / "sample-reel.mp4").stat().st_size // 1024, "KB")


if __name__ == "__main__":
    main()
