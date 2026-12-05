#!/bin/bash
# Creates and boots the simulator for one QA device, grants the permissions the tests need, and puts the QA footage
# in its Photos library and in Files ("On My iPhone/iPad"). Prints "UDID|device name" on the last line.
# Usage: qa-sim.sh <iphone-small|iphone-max|ipad-mini|ipad-pro> <fixtures folder> <bundle id>
set -uo pipefail
KIND="$1"; FIX="$2"; BUNDLE="$3"

RUNTIME=${QA_RUNTIME:-$(xcrun simctl list runtimes -j | python3 -c '
import json,sys
rs=[r for r in json.load(sys.stdin)["runtimes"] if r.get("platform")=="iOS" and r.get("isAvailable")]
rs.sort(key=lambda r: [int(x) for x in r["version"].split(".")])
print(rs[-1]["identifier"] if rs else "")')}
echo "Runtime: $RUNTIME" >&2

case "$KIND" in
  iphone-ios16) PATTERNS=("iPhone 14$") ;;
  iphone-small) PATTERNS=("iPhone SE (3rd generation)" "iPhone 16e" "iPhone 17e" "iPhone 13 mini" "iPhone 16$" "iPhone 17$") ;;
  iphone-max)   PATTERNS=("iPhone 17 Pro Max" "iPhone 16 Pro Max" "iPhone 16 Plus" "iPhone Air") ;;
  ipad-mini)    PATTERNS=("iPad mini (A17 Pro)" "iPad mini" ) ;;
  ipad-pro)     PATTERNS=("iPad Pro 13-inch (M5)" "iPad Pro 13-inch (M4)" "iPad Pro (12.9-inch)" "iPad Air 13-inch") ;;
  *) echo "unknown device $KIND" >&2; exit 2 ;;
esac

TYPES=$(xcrun simctl list devicetypes -j)
UDID=""; NAME=""
for pat in "${PATTERNS[@]}"; do
  TYPE_ID=$(echo "$TYPES" | python3 -c '
import json,sys
pat=sys.argv[1]
exact=pat.endswith("$")
p=pat[:-1] if exact else pat
for t in json.load(sys.stdin)["devicetypes"]:
    if (t["name"] == p) if exact else t["name"].startswith(p):
        print(t["identifier"] + "|" + t["name"]); break' "$pat")
  [ -z "$TYPE_ID" ] && continue
  ID="${TYPE_ID%%|*}"; NM="${TYPE_ID#*|}"
  if U=$(xcrun simctl create "QA $NM" "$ID" "$RUNTIME" 2>/dev/null); then UDID="$U"; NAME="$NM"; break; fi
  echo "could not create $NM on $RUNTIME" >&2
done
if [ -z "$UDID" ]; then echo "no simulator for $KIND" >&2; exit 3; fi
echo "Created $NAME ($UDID)" >&2

xcrun simctl boot "$UDID" >&2 || true
xcrun simctl bootstatus "$UDID" -b >&2 || true
for svc in photos photos-add microphone; do xcrun simctl privacy "$UDID" grant "$svc" "$BUNDLE" >&2 || true; done

# Photos: two videos and a photo for the picker.
xcrun simctl addmedia "$UDID" "$FIX/photo.jpg" "$FIX/clip25.mp4" "$FIX/rotated.mov" >&2 || echo "addmedia failed" >&2

# Files: open the Files app once so its local storage exists, then copy the footage there.
# On a slow runner the group container can take longer than one launch to appear: retry, then look for it on disk.
LOCAL=""
for attempt in 1 2 3 4 5 6; do
  xcrun simctl launch "$UDID" com.apple.DocumentsApp >/dev/null 2>&1 || true
  sleep $((attempt * 5))
  xcrun simctl terminate "$UDID" com.apple.DocumentsApp >/dev/null 2>&1 || true
  LOCAL=$(xcrun simctl get_app_container "$UDID" com.apple.DocumentsApp group.com.apple.FileProvider.LocalStorage 2>/dev/null || true)
  if [ -z "$LOCAL" ]; then
    for meta in "$HOME/Library/Developer/CoreSimulator/Devices/$UDID/data/Containers/Shared/AppGroup"/*/.com.apple.mobile_container_manager.metadata.plist; do
      [ -f "$meta" ] || continue
      if plutil -p "$meta" 2>/dev/null | grep -q "group.com.apple.FileProvider.LocalStorage"; then LOCAL=$(dirname "$meta"); break; fi
    done
  fi
  [ -n "$LOCAL" ] && break
  echo "Files local storage not there yet (attempt $attempt)" >&2
done
if [ -n "$LOCAL" ]; then
  mkdir -p "$LOCAL/File Provider Storage"
  cp "$FIX/clip25.mp4" "$FIX/rotated.mov" "$FIX/music.m4a" "$FIX/warm.cube" "$LOCAL/File Provider Storage/" >&2 || true
  echo "Files storage: $LOCAL/File Provider Storage" >&2
  ls -la "$LOCAL/File Provider Storage" >&2 || true
else
  echo "Files local storage not found" >&2
fi
echo "$UDID|$NAME"
