#!/bin/sh
# Flings through a library of 1,000 made-up books for 30 seconds and prints frame
# times. Then opens a book and goes back, and filters the library, and prints how long
# each took.
# Usage: tool/fling.sh [--busy] [device id]
#
# Run it on a phone. Emulators say nothing about frame times. Installs an app of its
# own, so the real one and its books are left alone.
#
# --busy  downloads and plays at the same time, and also opens the player
set -eu
cd "$(dirname "$0")/.."

package=dev.abraham.roam.fake
busy=false
if [ "${1:-}" = --busy ]; then busy=true; shift; fi
if [ $# -gt 0 ]; then export ANDROID_SERIAL="$1"; fi

flutter build apk --profile -t tool/fake_main.dart \
  --dart-define=RECORD_FRAMES=true --dart-define=BOOKS=1000 "--dart-define=BUSY=$busy"
adb install -r build/app/outputs/flutter-apk/app-profile.apk
# Otherwise the books are there after a few times, and nothing is downloaded anymore. That
# changes the frame times by more than a millisecond.
if [ "$busy" = true ]; then adb shell pm clear "$package" >/dev/null; fi
adb shell pm grant "$package" android.permission.POST_NOTIFICATIONS
# Android reopens the app if it was open. Let that finish before stopping it.
sleep 3
adb shell am force-stop "$package"
adb shell am start -W -n "$package/dev.abraham.roam.MainActivity"

echo 'Waiting for the library and its covers'
sleep "${WARM_UP:-20}"
if [ "$busy" = true ]; then sleep 20; fi

adb logcat -c
size=$(adb shell wm size | tail -1 | sed 's/.*: //')
x=$((${size%x*} / 2))
bottom=$((${size#*x} * 3 / 4))
top=$((${size#*x} / 4))
adb shell "end=\$((\$(date +%s) + 30)); while [ \$(date +%s) -lt \$end ]; do for i in 1 2 3 4; do input swipe $x $bottom $x $top 80; done; done"

# The app reports once it has drawn nothing for 3 seconds. Playing prevents that,
# and leaving the app stops it.
adb shell input keyevent KEYCODE_HOME
sleep 6
adb logcat -d -s flutter | grep -E 'FRAMES|EVENT' || echo 'Nothing scrolled. Is the screen unlocked?'

echo 'Opening a book and going back, 3 times'
adb shell am start -W -n "$package/dev.abraham.roam.MainActivity" >/dev/null
sleep 2
adb logcat -c
for _ in 1 2 3; do
  adb shell input tap "$x" "$((${size#*x} / 2))"
  sleep 2
  adb shell input keyevent KEYCODE_BACK
  sleep 2
done
adb logcat -d -s flutter | grep PAGE || echo 'No page was opened.'

if [ "$busy" = true ]; then
  echo 'Opening the player and going back, 3 times'
  # The cover in the bar. It can't be searched for, since the screen never stops changing.
  density=$(adb shell wm density | tail -1 | sed 's/.*: //')
  adb logcat -c
  for _ in 1 2 3; do
    adb shell input tap "$((64 * density / 160))" "$((${size#*x} - 88 * density / 160))"
    sleep 2
    adb shell input keyevent KEYCODE_BACK
    sleep 2
  done
  adb logcat -d -s flutter | grep PAGE || echo 'The player was not opened.'
fi

echo 'Filtering the library, and showing all of it again, 3 times'
adb shell am force-stop "$package"
adb shell am start -W -n "$package/dev.abraham.roam.MainActivity" >/dev/null
sleep 5
adb shell uiautomator dump /sdcard/roam.xml >/dev/null
bounds=$(adb shell cat /sdcard/roam.xml | tr '>' '\n' | grep '"In progress' |
  sed 's/.*bounds="\[\([0-9]*\),\([0-9]*\)\]\[\([0-9]*\),\([0-9]*\)\].*/\1 \2 \3 \4/' | head -1)
adb shell rm -f /sdcard/roam.xml
if [ -z "$bounds" ]; then echo 'There are no filters on the screen.'; exit; fi
# shellcheck disable=SC2086
set -- $bounds
adb logcat -c
for _ in 1 2 3 4 5 6; do
  adb shell input tap $((($1 + $3) / 2)) $((($2 + $4) / 2))
  sleep 1
done
adb logcat -d -s flutter | grep FILTER || echo 'Nothing was filtered.'
