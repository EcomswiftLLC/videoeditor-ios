#!/usr/bin/env python3
"""Checks the videos the UI tests exported inside the simulator, on the host, with ffprobe and ffmpeg.

For each <export>.mp4 with a <export>.mp4.qa.json sidecar (written by the debug build), it compares what was
chosen (size, fps, codec, duration, sound) with what the file really holds, decodes every frame, and looks for black
frames at the cuts (a dip is expected only in a "fade to black" transition).
Usage: verify-exports.py <exports folder> <report.json>   (exit 1 on any failure)
"""
import json
import os
import re
import subprocess
import sys


def probe(path):
    out = subprocess.run(["ffprobe", "-v", "error", "-show_streams", "-show_format", "-of", "json", path],
                         capture_output=True, text=True, check=True).stdout
    return json.loads(out)


def rate(text):
    num, _, den = text.partition("/")
    return float(num) / float(den or 1) if float(den or 1) else 0.0


def black_intervals(path):
    run = subprocess.run(["ffmpeg", "-hide_banner", "-i", path, "-vf", "blackdetect=d=0.02:pix_th=0.06", "-an", "-f", "null", "-"],
                         capture_output=True, text=True)
    found = []
    for m in re.finditer(r"black_start:([\d.]+) black_end:([\d.]+)", run.stderr):
        found.append((float(m.group(1)), float(m.group(2))))
    return found, run.returncode


def decoded_frames(path):
    out = subprocess.run(["ffprobe", "-v", "error", "-count_frames", "-select_streams", "v:0",
                          "-show_entries", "stream=nb_read_frames", "-of", "csv=p=0", path],
                         capture_output=True, text=True).stdout.strip()
    try:
        return int(out.split(",")[0])
    except ValueError:
        return -1


def main():
    folder, report_path = sys.argv[1], sys.argv[2]
    results, failed = [], False
    files = sorted(f for f in os.listdir(folder) if f.endswith(".mp4")) if os.path.isdir(folder) else []
    for name in files:
        path = os.path.join(folder, name)
        sidecar = path + ".qa.json"
        if not os.path.exists(sidecar):
            continue
        want = json.load(open(sidecar))
        info = probe(path)
        video = next((s for s in info["streams"] if s["codec_type"] == "video"), None)
        audio = [s for s in info["streams"] if s["codec_type"] == "audio"]
        problems = []
        if video is None:
            problems.append("no video stream")
        else:
            if (video["width"], video["height"]) != (want["width"], want["height"]):
                problems.append(f"size {video['width']}x{video['height']} != {want['width']}x{want['height']}")
            fps = rate(video.get("avg_frame_rate", "0/1"))
            if abs(fps - want["fps"]) > 1.5:
                problems.append(f"fps {fps:.2f} != {want['fps']}")
            codec = video["codec_name"]
            expected = "hevc" if want["codec"] == "hevc" else "h264"
            if codec != expected:
                problems.append(f"codec {codec} != {expected}")
        duration = float(info["format"].get("duration", 0))
        if abs(duration - want["duration"]) > 1.0 / want["fps"] + 0.06:
            problems.append(f"duration {duration:.3f} != {want['duration']:.3f}")
        if bool(audio) != bool(want["expectAudio"]):
            problems.append(f"audio track present={bool(audio)} expected={want['expectAudio']}")
        frames = decoded_frames(path)
        expected_frames = want["duration"] * want["fps"]
        if frames < 0 or abs(frames - expected_frames) > want["fps"] * 0.1 + 2:
            problems.append(f"decoded {frames} frames, expected about {expected_frames:.0f}")
        blacks, _ = black_intervals(path)
        cut_problems = []
        for (b0, b1) in blacks:
            fade = [c for c in want["cuts"] if c["transition"] == "fadeBlack" and abs(c["time"] - (b0 + b1) / 2) < c["overlap"] + 0.1]
            if not fade:
                cut_problems.append(f"black {b0:.3f}-{b1:.3f}")
        problems += cut_problems
        row = {"file": name, "want": want, "fps": rate(video.get("avg_frame_rate", "0/1")) if video else 0,
               "codec": video["codec_name"] if video else None, "duration": duration, "frames": frames,
               "audio": bool(audio), "black": blacks, "problems": problems}
        results.append(row)
        print(("FAIL " if problems else "ok   ") + name + (": " + "; ".join(problems) if problems else ""))
        failed = failed or bool(problems)
    json.dump(results, open(report_path, "w"), indent=2)
    if not results:
        print("no exports with a sidecar found in", folder)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
