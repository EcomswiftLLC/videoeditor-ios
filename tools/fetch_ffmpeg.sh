#!/bin/bash
# Downloads the LGPL FFmpeg xcframework and headers from the public build repo and checks their SHA-256 against the
# values pinned below. The values are NOT read from the release: they are the digests GitHub reports for the release
# assets (gh release view v7.1.1-3 -R EcomswiftLLC/ffmpeg-ios-lgpl --json assets), so a changed or replaced release
# file fails here. To move to a new FFmpeg release, change tools/ffmpeg-release.txt and both values together.
# Usage: tools/fetch_ffmpeg.sh   (CI runs it before `xcodegen generate`)
set -euo pipefail
cd "$(dirname "$0")/.."
TAG="${1:-$(cat tools/ffmpeg-release.txt)}"
REPO="EcomswiftLLC/ffmpeg-ios-lgpl"
BASE="https://github.com/$REPO/releases/download/$TAG"

pinned_sha256() {
  case "$TAG:$1" in
    v7.1.1-3:FFmpegLGPL.xcframework.zip) echo "43095da81e45de7e9ea0da9b1a5e7d317102f20fcbeac1a1649f95082b117f8f" ;;
    v7.1.1-3:FFmpegLGPL-headers.zip)     echo "e8fb347a7ebd02a95fc3ca9e9210d236eff03713fb5619a3fd527d66b3c21557" ;;
    *) echo "" ;;
  esac
}

rm -rf Vendor && mkdir -p Vendor && cd Vendor

for f in FFmpegLGPL.xcframework.zip FFmpegLGPL-headers.zip; do
  expected=$(pinned_sha256 "$f")
  if [ -z "$expected" ]; then
    echo "No SHA-256 is pinned for $f in release $TAG (see tools/fetch_ffmpeg.sh)" >&2
    exit 1
  fi
  curl -fsSL --retry 4 -o "$f" "$BASE/$f"
  actual=$(shasum -a 256 "$f" | awk '{print $1}')
  if [ "$expected" != "$actual" ]; then
    echo "Checksum mismatch for $f (pinned '$expected', got '$actual')" >&2
    exit 1
  fi
  unzip -q "$f"
  rm "$f"
done
echo "FFmpeg $TAG ready in Vendor/"
ls Vendor 2>/dev/null || ls
