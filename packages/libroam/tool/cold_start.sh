#!/bin/sh
# Starts the app 10 times with a library of 1,000 made-up books, and prints how long
# the stored books took to appear.
# Usage: tool/cold_start.sh [device id]
#
# Run it on a phone. This is a release build, since profile builds take much longer to
# start. Installs an app of its own, so the real one and its books are left alone.
set -eu
cd "$(dirname "$0")/.."

package=dev.abraham.libroam.fake
if [ $# -gt 0 ]; then export ANDROID_SERIAL="$1"; fi

flutter build apk --release -t tool/fake_main.dart \
  --dart-define=RECORD_FRAMES=true --dart-define=BOOKS=1000
adb install -r build/app/outputs/flutter-apk/app-release.apk
# Android reopens the app if it was open. Let that finish before stopping it.
sleep 3

# The first starts have to load the library, and are slower after an install, so they
# aren't counted.
for run in warm-up warm-up 1 2 3 4 5 6 7 8 9 10; do
  adb shell am force-stop "$package"
  sleep 2
  adb logcat -c
  adb shell am start -W -n "$package/dev.abraham.libroam.MainActivity" >/dev/null
  if [ "$run" = warm-up ]; then sleep 10; continue; fi
  sleep 4
  adb logcat -d -v epoch | awk -v run="$run" '
    /START u0.*dev.abraham.libroam.fake/ && !start { start = $1 }
    /FIRST_BOOKS/ { shown = $NF }
    END {
      if (!shown) print run ": no books"
      else printf "%s: %d ms\n", run, (shown - start) * 1000
    }'
done
