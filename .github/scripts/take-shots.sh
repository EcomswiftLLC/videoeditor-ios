#!/bin/bash
# Screenshots of every debug screen and the store captures on one booted simulator. Usage: take-shots.sh <device id>
DEST="$1"
xcrun simctl boot "$DEST" || true
xcrun simctl bootstatus "$DEST" -b || true
xcrun simctl ui "$DEST" appearance dark || true
APP=$(find build/dd -name Montara.app -maxdepth 6 | head -1)
xcrun simctl install "$DEST" "$APP"
mkdir -p shots store
for SCREEN in $SCREENS; do
  xcrun simctl terminate "$DEST" "$BUNDLE_ID" || true
  xcrun simctl launch "$DEST" "$BUNDLE_ID" -mtNoAds YES -mtScreen "$SCREEN" || true
  sleep 12
  # Two videos are really being compressed; give the encoder time to finish.
  [ "$SCREEN" = "compress-results" ] && sleep 40
  xcrun simctl io "$DEST" screenshot "shots/$SCREEN.png" || true
done
# A clean status bar (9:41, full battery and signal), as on the store listing.
xcrun simctl status_bar "$DEST" override --time 9:41 --batteryState discharging --batteryLevel 100 --wifiBars 3 --cellularBars 4 || true
for SHOT in $STORE_SHOTS; do
  xcrun simctl terminate "$DEST" "$BUNDLE_ID" || true
  xcrun simctl launch "$DEST" "$BUNDLE_ID" -mtNoAds YES -mtScreen "shot-$SHOT" || true
  # Real compositor output on the simulator: give the player time to render.
  sleep 25
  [ "$SHOT" = "compress" ] && sleep 35
  xcrun simctl io "$DEST" screenshot "store/$SHOT.png" || true
done
xcrun simctl status_bar "$DEST" clear || true
ls shots store
