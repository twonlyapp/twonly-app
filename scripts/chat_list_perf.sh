#!/usr/bin/env bash
#
# Measures the swipe from the camera to the chat list on a connected Android
# phone, in a profile build, with the account from docs/perf seeded into the
# app (integration_test/chat_list_perf_test.dart). The swipes are real
# touches from `adb shell input swipe`.
#
# Usage: scripts/chat_list_perf.sh [-s SERIAL] [-n] [-c CYCLES] [-o OUT] [-b] [-t]
#
#   -s SERIAL  adb serial of the phone (default: the only one connected)
#   -n         do not seed again; reuse the data of the previous run
#   -c CYCLES  swipes to the chats after the first one (default: 10)
#   -o OUT     where the results go (default: build/perf/<timestamp>.json)
#   -b         record every widget build in the timeline (slower frames)
#   -t         trace the first (cold) swipe to the chats, not the last one
#
# WIPES ALL DATA of the profile app (eu.twonly.profiling), and installs it
# with every runtime permission granted, so no dialog covers the camera.
# Wi-Fi is off while it runs: profile builds ignore the test API override,
# so the fake account must not reach the server. Mobile data stays as it is,
# so put the phone in airplane mode first. Do not touch the phone meanwhile.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PACKAGE="eu.twonly.profiling"
ASSETS="$PROJECT_ROOT/build/store_screenshots/assets"
TARGET="integration_test/chat_list_perf_test.dart"
APK="$PROJECT_ROOT/build/app/outputs/flutter-apk/app-profile.apk"
SERIAL=""
SEED=true
CYCLES=10
OUT=""
EXTRA_DEFINES=()

while getopts ":s:nc:o:bth" opt; do
  case "$opt" in
    s) SERIAL="$OPTARG" ;;
    n) SEED=false ;;
    c) CYCLES="$OPTARG" ;;
    o) OUT="$OPTARG" ;;
    b) EXTRA_DEFINES+=(--dart-define=PERF_PROFILE_BUILDS=true) ;;
    t) EXTRA_DEFINES+=(--dart-define=PERF_TRACE_COLD=true) ;;
    h) sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "unknown option, see -h" >&2; exit 2 ;;
  esac
done

if [ -z "$SERIAL" ]; then
  SERIAL="$(adb devices | awk 'NR > 1 && $2 == "device" { print $1 }' | head -n 1)"
fi
[ -n "$SERIAL" ] || { echo "no phone connected" >&2; exit 1; }
ADB=(adb -s "$SERIAL")
[ -n "$OUT" ] || OUT="$PROJECT_ROOT/build/perf/$(date +%Y%m%d-%H%M%S).json"
mkdir -p "$(dirname "$OUT")"
LOG="${OUT%.json}.log"

cd "$PROJECT_ROOT"
echo "==> building the profile APK"
TWONLY_ONLY_ABI="$("${ADB[@]}" shell getprop ro.product.cpu.abi | tr -d '\r')" \
  flutter build apk --profile --target="$TARGET" \
  --dart-define=PERF_SEED="$SEED" --dart-define=PERF_CYCLES="$CYCLES" \
  ${EXTRA_DEFINES[@]+"${EXTRA_DEFINES[@]}"}
# -g grants the camera, microphone and the rest up front. flutter drive only
# reinstalls a prebuilt APK with -r, which keeps them, and does not
# uninstall it afterwards.
"${ADB[@]}" install -r -g "$APK" >/dev/null

# Photo avatars come from a store screenshot run (take_screenshots.sh).
if [ -d "$ASSETS" ]; then
  "${ADB[@]}" shell rm -rf /data/local/tmp/twonly_perf
  "${ADB[@]}" shell mkdir -p /data/local/tmp/twonly_perf
  for file in "$ASSETS"/avatar_*.webp "$ASSETS"/patagonia_avatar.webp "$ASSETS"/sticker_*.webp; do
    [ -f "$file" ] && "${ADB[@]}" push "$file" /data/local/tmp/twonly_perf/ >/dev/null
  done
  "${ADB[@]}" shell chmod 644 '/data/local/tmp/twonly_perf/*'
  "${ADB[@]}" shell run-as "$PACKAGE" sh -c \
    "'mkdir -p cache/perf_assets && cp /data/local/tmp/twonly_perf/* cache/perf_assets/'"
else
  echo "no photo avatars in $ASSETS: run docs/screenshots/take_screenshots.sh once" >&2
fi

WIFI_WAS_ON="$("${ADB[@]}" shell settings get global wifi_on | tr -d '\r')"
DRIVE_PID=""
cleanup() {
  [ -n "$DRIVE_PID" ] && kill "$DRIVE_PID" 2>/dev/null || true
  if [ "$WIFI_WAS_ON" != "0" ]; then "${ADB[@]}" shell svc wifi enable || true; fi
}
trap cleanup EXIT
"${ADB[@]}" shell svc wifi disable
"${ADB[@]}" shell input keyevent KEYCODE_WAKEUP

echo "==> running the test (log: $LOG)"
flutter drive --profile --no-dds --endless-trace-buffer \
  --use-application-binary="$APK" \
  --driver=test_driver/integration_test.dart \
  --target="$TARGET" \
  -d "$SERIAL" >"$LOG" 2>&1 &
DRIVE_PID=$!

until grep -q "PERF ready" "$LOG"; do
  kill -0 "$DRIVE_PID" 2>/dev/null || { tail -n 40 "$LOG"; echo "the test ended early" >&2; exit 1; }
  sleep 0.5
done

# A quick thumb swipe across the middle of the screen, in physical pixels.
read -r WIDTH HEIGHT < <("${ADB[@]}" shell wm size | awk -F'[ x]' '/Physical/ { print $3, $4 }' | tr -d '\r')
Y=$((HEIGHT * 45 / 100))
LEFT=$((WIDTH * 15 / 100))
RIGHT=$((WIDTH * 85 / 100))
echo "==> swiping ($((CYCLES * 2 + 1)) swipes on ${WIDTH}x${HEIGHT})"
for i in $(seq 0 $((CYCLES * 2))); do
  if [ $((i % 2)) -eq 0 ]; then
    "${ADB[@]}" shell input swipe "$LEFT" "$Y" "$RIGHT" "$Y" 200 # camera -> chats
  else
    "${ADB[@]}" shell input swipe "$RIGHT" "$Y" "$LEFT" "$Y" 200 # chats -> camera
  fi
  sleep 4
done

wait "$DRIVE_PID"
DRIVE_PID=""
grep "PERF" "$LOG" | sed 's/^I\/flutter ([0-9]*): //'
cp build/integration_response_data.json "$OUT"
echo "results: $OUT"
