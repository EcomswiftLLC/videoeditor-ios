#!/bin/bash
# QA footage for the test matrix (macOS runner: needs ffmpeg, `say`, `sips`, python3).
# Real Pexels clips (Pexels License, the same sources as the bundled sample, see tools/make_samples.py) re-encoded into
# the heavy formats people shoot: 4K HEVC 60 fps portrait and landscape, a rotated phone clip, an HLG HDR clip, a clip
# with speech (macOS `say`), music and sound effects, a 48 MP photo, a HEIC photo, a .cube LUT and a green-screen clip.
# Usage: make-qa-fixtures.sh <output folder>
set -uo pipefail
OUT="${1:-qa-fixtures}"
mkdir -p "$OUT" qa-cache
UA="Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
SAMPLES=Sources/Resources/Samples
LOG="$OUT/fixtures-log.txt"
: > "$LOG"
note() { echo "$*" | tee -a "$LOG"; }

fetch() { # <pexels path> <cache name>
  local dest="qa-cache/$2"
  if [ -s "$dest" ]; then return 0; fi
  if curl -fsSL -A "$UA" --retry 3 --retry-delay 3 -o "$dest" "https://videos.pexels.com/video-files/$1"; then
    note "downloaded $2 from Pexels ($1)"
    return 0
  fi
  rm -f "$dest"
  note "WARNING: could not download $1"
  return 1
}

# Falls back to a moving test pattern when a download fails, so the run still has every format.
source_or_pattern() { # <cache name> <w> <h> <fps> <seconds>
  local f="qa-cache/$1"
  if [ -s "$f" ]; then echo "-i $f"; else echo "-f lavfi -i testsrc2=size=$2x$3:rate=$4:duration=$5"; fi
}

fetch 29285421/12630606_1080_1920_60fps.mp4 ocean60.mp4
fetch 38542191/16370014_1080_1920_60fps.mp4 mountain60.mp4
fetch 32192846/13728971_1080_1920_30fps.mp4 golden30.mp4
fetch 40937394/17502323_1080_1920_25fps.mp4 city25.mp4
fetch 6963730/6963730-hd_1080_1920_24fps.mp4 coffee24.mp4

MUSIC="$SAMPLES/night-edit-100bpm.m4a"
cp "$MUSIC" "$OUT/music.m4a"
ffmpeg -v error -y -i "$MUSIC" -c:a libmp3lame -b:a 192k "$OUT/music.mp3" && note "music.mp3 ok"
ffmpeg -v error -y -f lavfi -i "sine=frequency=880:duration=0.25" -f lavfi -i "anoisesrc=d=0.5:c=pink:a=0.4" \
  -filter_complex "[0][1]concat=n=2:v=0:a=1,afade=t=out:st=0.5:d=0.25" -ar 44100 -ac 1 "$OUT/sfx.wav" && note "sfx.wav ok"

HEVC="-c:v libx265 -preset ultrafast -crf 26 -tag:v hvc1 -x265-params log-level=error"
AUD="-c:a aac -b:a 128k"

# 4K HEVC 60 fps, portrait (2160x3840) and landscape (3840x2160), each with a sound track.
ffmpeg -v error -y $(source_or_pattern ocean60.mp4 1080 1920 60 10) -i "$MUSIC" -t 8 -map 0:v:0 -map 1:a:0 \
  -vf "scale=2160:3840:flags=lanczos,fps=60,format=yuv420p" $HEVC $AUD "$OUT/uhd60_portrait.mov" && note "uhd60_portrait.mov ok"
ffmpeg -v error -y $(source_or_pattern mountain60.mp4 1080 1920 60 10) -i "$MUSIC" -t 8 -map 0:v:0 -map 1:a:0 \
  -vf "crop=1080:608,scale=3840:2160:flags=lanczos,fps=60,format=yuv420p" $HEVC $AUD "$OUT/uhd60_landscape.mov" && note "uhd60_landscape.mov ok"

# A phone-style rotated clip: landscape pixels with a 90 degree display matrix (shows as portrait).
ffmpeg -v error -y $(source_or_pattern golden30.mp4 1080 1920 30 8) -i "$MUSIC" -t 6 -map 0:v:0 -map 1:a:0 \
  -vf "transpose=2,scale=1920:1080,format=yuv420p" -c:v libx264 -preset veryfast -crf 22 $AUD qa-cache/sideways.mov \
  && ffmpeg -v error -y -display_rotation:v:0 -90 -i qa-cache/sideways.mov -c copy "$OUT/rotated.mov" && note "rotated.mov ok"

# HLG HDR (10-bit HEVC, BT.2020) and the same picture in SDR for colour comparisons.
if ffmpeg -v error -y $(source_or_pattern golden30.mp4 1080 1920 30 8) -i "$MUSIC" -t 6 -map 0:v:0 -map 1:a:0 \
  -vf "scale=1080:1920,zscale=tin=bt709:t=arib-std-b67:pin=bt709:p=bt2020:min=bt709:m=bt2020nc:rin=tv:r=tv,format=yuv420p10le,setparams=color_primaries=bt2020:color_trc=arib-std-b67:colorspace=bt2020nc" \
  -c:v libx265 -preset ultrafast -crf 22 -tag:v hvc1 -profile:v main10 \
  -x265-params "log-level=error:colorprim=bt2020:transfer=arib-std-b67:colormatrix=bt2020nc" \
  -color_primaries bt2020 -color_trc arib-std-b67 -colorspace bt2020nc $AUD "$OUT/hdr_hlg.mov"; then
  note "hdr_hlg.mov ok (zscale BT.709 -> HLG BT.2020 conversion)"
else
  ffmpeg -v error -y $(source_or_pattern golden30.mp4 1080 1920 30 8) -i "$MUSIC" -t 6 -map 0:v:0 -map 1:a:0 \
    -vf "scale=1080:1920,format=yuv420p10le,setparams=color_primaries=bt2020:color_trc=arib-std-b67:colorspace=bt2020nc" -c:v libx265 -preset ultrafast -crf 22 -tag:v hvc1 -profile:v main10 \
    -x265-params "log-level=error:colorprim=bt2020:transfer=arib-std-b67:colormatrix=bt2020nc" \
    -color_primaries bt2020 -color_trc arib-std-b67 -colorspace bt2020nc $AUD "$OUT/hdr_hlg.mov" \
    && note "hdr_hlg.mov ok (HLG tags on the SDR picture: this ffmpeg has no zscale)"
fi
ffmpeg -v error -y $(source_or_pattern golden30.mp4 1080 1920 30 8) -t 6 -an -vf "scale=1080:1920,format=yuv420p" \
  -c:v libx264 -preset veryfast -crf 20 -color_primaries bt709 -color_trc bt709 -colorspace bt709 "$OUT/hdr_sdr_ref.mov" && note "hdr_sdr_ref.mov ok"

# 25 fps and 24 fps H.264 clips (mixed frame rates).
ffmpeg -v error -y $(source_or_pattern city25.mp4 1080 1920 25 8) -i "$MUSIC" -t 6 -map 0:v:0 -map 1:a:0 \
  -vf "scale=1080:1920,fps=25,format=yuv420p" -c:v libx264 -preset veryfast -crf 22 $AUD "$OUT/clip25.mp4" && note "clip25.mp4 ok"

# Speech for auto captions (macOS text to speech, our own words).
SENTENCE="Montara makes captions on your device. This short sentence checks the speech recognizer. Thank you for watching."
say -v Samantha -r 165 -o qa-cache/speech.aiff "$SENTENCE" 2>>"$LOG" || say -o qa-cache/speech.aiff "$SENTENCE"
echo "$SENTENCE" > "$OUT/speech.txt"
ffmpeg -v error -y -i qa-cache/speech.aiff -c:a aac -b:a 128k -ar 44100 "$OUT/speech.m4a" && note "speech.m4a ok"
SPEECH_LEN=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$OUT/speech.m4a")
ffmpeg -v error -y -stream_loop -1 $(source_or_pattern coffee24.mp4 1080 1920 24 12) -i "$OUT/speech.m4a" -t "$SPEECH_LEN" \
  -map 0:v:0 -map 1:a:0 -vf "scale=1080:1920,fps=24,format=yuv420p" -c:v libx264 -preset veryfast -crf 22 $AUD "$OUT/speech.mov" \
  && note "speech.mov ok ($SPEECH_LEN s)"

# Green screen: a red square on chroma green.
ffmpeg -v error -y -f lavfi -i "color=c=0x00B040:s=1080x1920:r=30:d=4" -f lavfi -i "sine=frequency=440:duration=4" \
  -vf "drawbox=x=340:y=760:w=400:h=400:color=red@1:t=fill,format=yuv420p" -c:v libx264 -preset veryfast -crf 18 $AUD -shortest \
  "$OUT/green.mov" && note "green.mov ok"

# Photos: the bundled dunes JPEG, a 48 MP JPEG and a HEIC.
cp "$SAMPLES/desert-dunes.jpg" "$OUT/photo.jpg"
ffmpeg -v error -y -i "$SAMPLES/desert-dunes.jpg" -vf "scale=8064:6048:force_original_aspect_ratio=increase:flags=lanczos,crop=8064:6048" -q:v 3 "$OUT/photo_48mp.jpg" && note "photo_48mp.jpg ok"
sips -s format heic "$SAMPLES/desert-dunes.jpg" --out "$OUT/photo.heic" >/dev/null 2>&1 && note "photo.heic ok" || note "WARNING: no HEIC"

# A warm 17-point LUT and a broken one.
python3 - "$OUT" <<'PY'
import sys, os
out = sys.argv[1]
n = 17
with open(os.path.join(out, "warm.cube"), "w") as f:
    f.write('TITLE "QA warm"\nLUT_3D_SIZE %d\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n' % n)
    for b in range(n):
        for g in range(n):
            for r in range(n):
                R, G, B = r / (n - 1), g / (n - 1), b / (n - 1)
                f.write("%.6f %.6f %.6f\n" % (min(1, R * 1.12 + 0.03), G, max(0, B * 0.82)))
with open(os.path.join(out, "broken.cube"), "w") as f:
    f.write("LUT_3D_SIZE 17\n0.1 0.2\nnot a number\n")
PY
note "warm.cube and broken.cube ok"

# What was made, for the log.
for f in "$OUT"/*.mov "$OUT"/*.mp4; do
  [ -f "$f" ] || continue
  echo "== $(basename "$f")" >> "$LOG"
  ffprobe -v error -show_entries stream=codec_name,width,height,r_frame_rate,pix_fmt,color_transfer,color_primaries:stream_side_data=rotation:format=duration -of compact "$f" >> "$LOG" 2>&1
done
ls -la "$OUT"
cat "$LOG"
