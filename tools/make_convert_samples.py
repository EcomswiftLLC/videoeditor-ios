"""Makes the three Convert sample files (Sources/Resources/ConvertSamples) from FFmpeg's built-in generators.

Run: python tools/make_convert_samples.py            (needs the ffmpeg command line tool on PATH, any recent version)

Nothing is downloaded and no footage, music or artwork from anyone else is used: the pictures come from FFmpeg's
synthetic sources (gradients and mandelbrot) and the sound is a soft three-note chord computed by aevalsrc.
So the clips are Ecom Swift LLC's own and need no media credit. The three files show three containers and codec
pairs the converter handles: MP4 (H.264 + AAC), MKV (H.264 + AAC) and AVI (MPEG-4 Part 2 + MP3).
Every clip is 5 seconds, 960 x 540, mono 44.1 kHz sound, metadata stripped, small enough to keep the app light.
"""
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "Sources" / "Resources" / "ConvertSamples"
SECONDS = 5
SIZE = "960x540"

# A quiet A minor chord with a short fade in and out, so the samples have real sound to convert or extract.
CHORD = ("aevalsrc=exprs='0.10*sin(2*PI*220*t)+0.07*sin(2*PI*261.63*t)+0.06*sin(2*PI*329.63*t)'"
         f":s=44100:d={SECONDS},afade=t=in:d=0.4,afade=t=out:st={SECONDS - 0.6}:d=0.6")

CLIPS = [
    # (file name, FFmpeg video source, encoder arguments)
    ("Colour-sweep.mp4",
     f"gradients=s={SIZE}:r=30:c0=0x0b1f3a:c1=0x2a7f9e:c2=0xf2b880:c3=0x7a3e6d:n=4:type=spiral:speed=0.02:seed=3"
     f":x0=0:y0=0:x1=960:y1=540:d={SECONDS}",
     ["-c:v", "libx264", "-preset", "slow", "-crf", "24", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "96k",
      "-movflags", "+faststart"]),
    ("Fractal-zoom.mkv",
     f"mandelbrot=s={SIZE}:r=24:start_scale=3:end_scale=1:end_pts={SECONDS * 24}:start_x=-0.6:start_y=0"
     f":outer=normalized_iteration_count,hue=s=0.55,trim=duration={SECONDS}",
     ["-c:v", "libx264", "-preset", "slow", "-crf", "26", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "96k"]),
    ("Soft-rings.avi",
     f"gradients=s={SIZE}:r=30000/1001:c0=0x7a3e6d:c1=0xf2b880:c2=0x2a7f9e:c3=0x0b1f3a:n=4:type=radial:speed=0.015"
     f":x0=360:y0=220:x1=900:y1=520:d={SECONDS}",
     ["-c:v", "mpeg4", "-vtag", "xvid", "-q:v", "4", "-pix_fmt", "yuv420p", "-c:a", "libmp3lame", "-b:a", "96k"]),
]


def main():
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        sys.exit("ffmpeg is not on PATH")
    OUT.mkdir(parents=True, exist_ok=True)
    for name, video, encode in CLIPS:
        target = OUT / name
        cmd = [ffmpeg, "-hide_banner", "-loglevel", "error", "-y",
               "-f", "lavfi", "-i", video, "-f", "lavfi", "-i", CHORD,
               "-map", "0:v", "-map", "1:a", "-t", str(SECONDS), "-ac", "1",
               "-map_metadata", "-1", "-fflags", "+bitexact", "-flags:v", "+bitexact", "-flags:a", "+bitexact",
               *encode, str(target)]
        subprocess.run(cmd, check=True)
        print(f"wrote {target.relative_to(ROOT)} ({target.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
