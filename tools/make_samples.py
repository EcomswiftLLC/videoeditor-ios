"""Builds Montara's bundled sample media (Sources/Resources/Samples) reproducibly.

Run: python tools/make_samples.py
- Downloads the chosen Pexels clips and photos (Pexels License: free to use, modification allowed, no attribution
  required; we credit anyway), trims each clip, scales to 1080x1920, removes the audio and re-encodes H.264.
- Synthesises the music bed "Night Edit" (our own composition, rendered in numpy, no samples or third-party audio)
  at 100 BPM and encodes it to AAC (.m4a).
- Writes samples.json (the SampleManifest format read by Sources/Engine/SampleProject.swift), credits.md and
  docs/store/media-credits.md, and checks every file with ffprobe.
Needs ffmpeg/ffprobe on PATH, numpy, scipy and Pillow.
"""
import json
import subprocess
import sys
import urllib.request
from datetime import date
from pathlib import Path

import numpy as np
from PIL import Image
from scipy.signal import lfilter

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "Sources/Resources/Samples"
CACHE = ROOT / "design/.cache/samples"     # downloads (git-ignored)
DOC = ROOT / "docs/store/media-credits.md"
RETRIEVED = "2026-11-29"
UA = {"User-Agent": "Mozilla/5.0"}

# Order matters: SampleProject puts videos[0..3] on the main track (0 gets the Velvet look, 1 a keyframed push-in,
# 2 the Coast look) and uses the last of the first five as the picture in picture.
VIDEOS = [
    dict(file="city-night.mp4", title="City lights", id=40937394, slug="stunning-aerial-view-of-cityscape-at-night",
         creator="Suarez Media", src="40937394/17502323_1080_1920_25fps.mp4", start=1.0, dur=6.0,
         desc="Aerial view of a city grid at night, lit avenues"),
    dict(file="golden-field.mp4", title="Golden hour", id=32192846, slug="golden-sunset-over-rural-field-landscape",
         creator="Hanifi Sarıkaya", src="32192846/13728971_1080_1920_30fps.mp4", start=3.0, dur=6.0,
         desc="Low sun over a rural field and hills"),
    dict(file="ocean-aerial.mp4", title="Open water", id=29285421, slug="dynamic-ocean-waves-captured-from-above",
         creator="Ne Hayaldesin", src="29285421/12630606_1080_1920_60fps.mp4", start=0.5, dur=6.0,
         desc="Top-down view of a wave breaking on deep blue water"),
    dict(file="mountain-clouds.mp4", title="Above the clouds", id=38542191, slug="aerial-view-of-foggy-mountain-valley",
         creator="Ahmet Mert", src="38542191/16370014_1080_1920_60fps.mp4", start=2.0, dur=6.0,
         desc="Aerial view of a mountain valley filled with low cloud"),
    dict(file="clay-hands.mp4", title="Clay", id=6693577, slug="a-person-creating-a-pot-out-of-clay",
         creator="cottonbro studio", src="6693577/6693577-hd_1080_2048_25fps.mp4", start=3.0, dur=6.0,
         desc="Close-up of hands shaping wet clay (hands only, no face)"),
    dict(file="coffee-pour.mp4", title="Morning pour", id=6963730, slug="pouring-coffee-on-ceramic-cup",
         creator="Cup of Couple", src="6963730/6963730-hd_1080_1920_24fps.mp4", start=4.0, dur=6.0,
         desc="An arm pours coffee from a carafe into a cup on a shelf (no face)"),
    dict(file="bokeh-lights.mp4", title="Light play", id=6133586, slug="blurred-colorful-lights",
         creator="Alexander Grey", src="6133586/6133586-hd_1080_1920_30fps.mp4", start=1.0, dur=6.0,
         desc="Out-of-focus coloured lights drifting on black"),
]
PHOTOS = [
    dict(file="desert-dunes.jpg", title="Dunes", id=28428819, slug="golden-sand-dunes-at-sunset-in-scenic-desert",
         creator="Chinar Minar", desc="Wind-rippled sand dunes in low golden light"),
    dict(file="mountain-lake.jpg", title="Still lake", id=35981963, slug="serene-mountain-lake-at-sunrise-with-reflective-waters",
         creator="정규송 Nui MALAMA", desc="Mountain lake at sunrise with reeds in the foreground"),
]
MUSIC = dict(file="night-edit-100bpm.m4a", title="Night Edit (100 BPM)", bpm=100, beats=64)


def fetch(url, dest):
    if dest.exists() and dest.stat().st_size > 0:
        return dest
    dest.parent.mkdir(parents=True, exist_ok=True)
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=180) as r:
        dest.write_bytes(r.read())
    return dest


def run(cmd):
    subprocess.run(cmd, check=True, capture_output=True)


def probe(path):
    out = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration:stream=codec_name,width,height",
                          "-of", "json", str(path)], check=True, capture_output=True, text=True).stdout
    return json.loads(out)


def encode_video(v):
    src = fetch("https://videos.pexels.com/video-files/" + v["src"], CACHE / f"{v['id']}.mp4")
    dst = OUT / v["file"]
    vf = "scale=1080:1920:force_original_aspect_ratio=increase,crop=1080:1920,fps=30,format=yuv420p"
    run(["ffmpeg", "-v", "error", "-y", "-ss", str(v["start"]), "-i", str(src), "-t", str(v["dur"]), "-an",
         "-vf", vf, "-c:v", "libx264", "-preset", "slow", "-profile:v", "high", "-level", "4.1",
         "-crf", "23", "-maxrate", "3.6M", "-bufsize", "7M", "-movflags", "+faststart", str(dst)])
    return dst


def encode_photo(p):
    src = fetch(f"https://images.pexels.com/photos/{p['id']}/pexels-photo-{p['id']}.jpeg?auto=compress&cs=tinysrgb&w=2400",
                CACHE / f"{p['id']}.jpg")
    im = Image.open(src).convert("RGB")
    im.thumbnail((1440, 2160), Image.LANCZOS)
    dst = OUT / p["file"]
    im.save(dst, quality=86, optimize=True, progressive=True)
    return dst


# --- the music bed -----------------------------------------------------------------------------------------------
SR = 44100


def note(midi):
    return 440.0 * 2 ** ((midi - 69) / 12)


def adsr(n, a, d, s, r):
    env = np.ones(n) * s
    a, d, r = int(a * SR), int(d * SR), int(r * SR)
    env[:a] = np.linspace(0, 1, a, endpoint=False)
    env[a:a + d] = np.linspace(1, s, d, endpoint=False)
    if r:
        env[-r:] *= np.linspace(1, 0, r)
    return env


def pad_voice(freq, n, rng):
    t = np.arange(n) / SR
    sig = np.zeros(n)
    for det in (-0.07, 0.0, 0.07):                # three slightly detuned saws, softened
        f = freq * 2 ** (det / 12)
        ph = rng.random()
        saw = 2 * ((t * f + ph) % 1) - 1
        sig += saw
    sig /= 3
    # gentle one-pole low-pass for warmth
    a = np.exp(-2 * np.pi * 1400 / SR)
    return lfilter([1 - a], [1, -a], sig)


def music():
    bpm, beats = MUSIC["bpm"], MUSIC["beats"]
    spb = 60 / bpm
    n = int(round(beats * spb * SR))
    L = np.zeros(n)
    R = np.zeros(n)
    rng = np.random.default_rng(7)
    bar = 4 * spb
    # Dm9, Bbmaj7, Fmaj7/A, C6/G: warm, unresolved, loops cleanly
    chords = [[50, 57, 60, 64, 65], [46, 53, 57, 62, 65], [45, 53, 57, 60, 64], [43, 52, 55, 60, 64]]
    bass = [38, 34, 33, 31]
    for b in range(beats // 4):
        ch = chords[b % 4]
        s0, s1 = int(b * bar * SR), int((b + 1) * bar * SR)
        seg = s1 - s0
        env = adsr(seg, 0.6, 0.8, 0.8, 0.5)
        for k, m in enumerate(ch):
            v = pad_voice(note(m + 12), seg, rng) * env * 0.055
            pan = 0.3 + 0.4 * (k / (len(ch) - 1))
            L[s0:s1] += v * (1 - pan)
            R[s0:s1] += v * pan
        # sub bass: root on beats 1 and 3, octave on the "and" of 4
        for off, m, ln in ((0, bass[b % 4], 1.6), (2, bass[b % 4], 1.6), (3.5, bass[b % 4] + 12, 0.45)):
            st = s0 + int(off * spb * SR)
            ln_n = min(int(ln * spb * SR), n - st)
            t = np.arange(ln_n) / SR
            v = np.sin(2 * np.pi * note(m) * t) * adsr(ln_n, 0.005, 0.1, 0.7, 0.08) * 0.22
            L[st:st + ln_n] += v
            R[st:st + ln_n] += v
    # drums
    for i in range(beats):
        st = int(i * spb * SR)
        # kick on every beat (four on the floor keeps beat detection clear)
        ln_n = min(int(0.32 * SR), n - st)
        t = np.arange(ln_n) / SR
        f = 48 + 90 * np.exp(-t * 28)
        kick = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t * 9) * 0.62
        L[st:st + ln_n] += kick
        R[st:st + ln_n] += kick
        # snap on 2 and 4 (from bar 2), soft noise burst through a band
        if i % 4 in (1, 3) and i >= 4:
            ln_s = min(int(0.18 * SR), n - st)
            noise = rng.standard_normal(ln_s)
            noise = np.diff(np.concatenate([[0], noise]))      # brighter
            snap = noise * np.exp(-np.arange(ln_s) / SR * 30) * 0.12
            L[st:st + ln_s] += snap * 0.9
            R[st:st + ln_s] += snap
        # closed hat on the off-beat
        hs = st + int(spb / 2 * SR)
        if hs < n:
            ln_h = min(int(0.05 * SR), n - hs)
            hat = np.diff(np.concatenate([[0], rng.standard_normal(ln_h)])) * np.exp(-np.arange(ln_h) / SR * 90) * 0.05
            L[hs:hs + ln_h] += hat * 0.7
            R[hs:hs + ln_h] += hat
    # a pluck motif over the last 8 bars
    motif = [74, 72, 69, 72, 77, 76, 72, 69]
    for b in range(8, beats // 4):
        for j, m in enumerate(motif[(b % 2) * 4:(b % 2) * 4 + 4]):
            st = int((b * 4 + j + 0.5) * spb * SR)
            ln_n = min(int(0.5 * SR), n - st)
            t = np.arange(ln_n) / SR
            v = (np.sin(2 * np.pi * note(m) * t) + 0.3 * np.sin(4 * np.pi * note(m) * t)) * np.exp(-t * 7) * 0.07
            L[st:st + ln_n] += v * 0.6
            R[st:st + ln_n] += v
    stereo = np.stack([L, R], 1)
    # tiny fades so the file starts and ends cleanly
    f = int(0.01 * SR)
    stereo[:f] *= np.linspace(0, 1, f)[:, None]
    stereo[-f:] *= np.linspace(1, 0, f)[:, None]
    stereo = np.tanh(stereo * 1.1) / np.tanh(1.1)
    stereo *= 0.89 / np.max(np.abs(stereo))           # peak -1 dBFS
    wav = CACHE / "music.wav"
    CACHE.mkdir(parents=True, exist_ok=True)
    import wave
    with wave.open(str(wav), "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes((stereo * 32767).astype("<i2").tobytes())
    dst = OUT / MUSIC["file"]
    run(["ffmpeg", "-v", "error", "-y", "-i", str(wav), "-c:a", "aac", "-b:a", "160k", "-movflags", "+faststart", str(dst)])
    return dst


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    rows = []
    for v in VIDEOS:
        p = encode_video(v)
        info = probe(p)
        st = info["streams"][0]
        rows.append(("video", v, p, float(info["format"]["duration"]), f"{st['width']}x{st['height']}"))
    for ph in PHOTOS:
        p = encode_photo(ph)
        w, h = Image.open(p).size
        rows.append(("photo", ph, p, None, f"{w}x{h}"))
    p = music()
    rows.append(("music", MUSIC, p, float(probe(p)["format"]["duration"]), "stereo 44.1 kHz"))

    manifest = {
        "title": "Weekend reel",
        "aspect": "9:16",
        "videos": [{"file": v["file"], "title": v["title"]} for v in VIDEOS],
        "photos": [{"file": ph["file"], "title": ph["title"]} for ph in PHOTOS],
        "music": [{"file": MUSIC["file"], "title": MUSIC["title"]}],
    }
    (OUT / "samples.json").write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8", newline="\n")

    total = 0
    table = ["| File | What it shows | Creator | Source | Licence | Changes | Pixels | Duration | Bytes |",
             "|---|---|---|---|---|---|---|---|---|"]
    for kind, m, path, dur, px in rows:
        size = path.stat().st_size
        total += size
        if kind == "music":
            table.append(f"| {m['file']} | Original music bed, {m['bpm']} BPM, {m['beats']} beats | Ecom Swift LLC "
                         f"(synthesised by tools/make_samples.py) | own work | Owned by Ecom Swift LLC | AAC 160 kbps | "
                         f"{px} | {dur:.2f} s | {size} |")
            continue
        page = f"https://www.pexels.com/{'video' if kind == 'video' else 'photo'}/{m['slug']}-{m['id']}/"
        if kind == "video":
            change = f"trimmed {m['start']:.1f}-{m['start'] + m['dur']:.1f} s, cropped/scaled to 1080x1920, 30 fps, audio removed, H.264 re-encode"
        else:
            change = "downscaled to fit 1440x2160, JPEG q86"
        table.append(f"| {m['file']} | {m['desc']} | {m['creator']} | {page} | Pexels License | {change} | {px} | "
                     f"{'' if dur is None else f'{dur:.2f} s'} | {size} |")
    body = "\n".join(table)
    head = ("# Sample media credits\n\n"
            "The sample project and store captures use the media below. Clips and photos come from Pexels "
            "(https://www.pexels.com) under the Pexels License (https://www.pexels.com/license/): free to use, "
            "including commercially, modification allowed, attribution not required. We credit the creators anyway. "
            f"Retrieved {RETRIEVED}. The music bed is original work synthesised in code by Ecom Swift LLC, with no "
            "samples, loops or third-party audio.\n\n"
            "None of the clips or photos shows an identifiable face, a logo, a brand or legible text "
            "(clay-hands and coffee-pour show hands and an arm only). The Pexels pages carry no editorial-only flag.\n\n")
    foot = f"\n\nTotal: {total / 1e6:.1f} MB. Rebuild with `python tools/make_samples.py`.\n"
    (OUT / "credits.md").write_text(head + body + foot, encoding="utf-8", newline="\n")
    # credits.txt: plain lines for the in-app licences screen (credits.md is excluded from the app bundle).
    plain = ["Sample clips and photos from Pexels, used under the Pexels License (pexels.com/license). Thank you to:"]
    for kind, m, path, dur, px in rows:
        if kind == "music":
            continue
        plain.append(f"{m['title']}: {m['creator']}, pexels.com/{'video' if kind == 'video' else 'photo'}/{m['id']}")
    plain.append(f"Music \"{MUSIC['title']}\": an original composition by Ecom Swift LLC.")
    (OUT / "credits.txt").write_text("\n".join(plain) + "\n", encoding="utf-8", newline="\n")
    DOC.write_text(head + body + foot, encoding="utf-8", newline="\n")
    for kind, m, path, dur, px in rows:
        print(f"{path.name:26s} {px:16s} {'' if dur is None else f'{dur:5.2f}s'} {path.stat().st_size / 1e6:5.2f} MB")
    print(f"total {total / 1e6:.2f} MB")
    if total > 25e6:
        sys.exit("samples exceed 25 MB")


if __name__ == "__main__":
    main()
