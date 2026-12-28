#!/bin/sh
# Builds the app like a release, installs it on a phone, and opens it. An app that is
# there is updated, and keeps its books, positions, and accounts.
# Usage: tool/install.sh [device id]
#
# Takes the ID for connecting Hardcover from HARDCOVER_CLIENT_ID, or else from GitHub.
#
# It is signed with the debug key of this computer, like `flutter run`. To update an app
# from a GitHub release, set ANDROID_KEYSTORE and ANDROID_KEYSTORE_PASSWORD to the key of
# those.
set -eu
cd "$(dirname "$0")/.."

package=dev.abraham.roam
apk=build/app/outputs/flutter-apk/app-release.apk
if [ $# -gt 0 ]; then export ANDROID_SERIAL="$1"; fi

# Before the build, which takes a while.
adb get-state >/dev/null
hardcover=${HARDCOVER_CLIENT_ID:-$(gh variable get HARDCOVER_CLIENT_ID)}

flutter build apk --release "--dart-define=HARDCOVER_CLIENT_ID=$hardcover"

if ! result=$(adb install -r "$apk" 2>&1); then
  echo "$result" >&2
  case "$result" in
    *INSTALL_FAILED_UPDATE_INCOMPATIBLE*)
      echo >&2
      echo 'The app on the phone has another key, so this one cannot update it. See the' >&2
      echo 'top of this script. Uninstalling it first would work too, but deletes its' >&2
      echo 'downloads, bookmarks, and positions that Libro.fm does not have yet.' >&2
      ;;
  esac
  exit 1
fi
echo "$result"
adb shell am start -n "$package/.MainActivity"
