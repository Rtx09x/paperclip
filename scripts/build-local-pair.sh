#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Produce matching packages for local device validation. Android's debug signing
# matches prior local installs. Public distribution uses its own signing process.
android_sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
if [[ -z "$android_sdk" && -f android/local.properties ]]; then
    android_sdk="$(sed -n 's/^sdk\.dir=//p' android/local.properties)"
fi
tools="$android_sdk/build-tools/35.0.0"
if [[ ! -x "$tools/aapt2" || ! -x "$tools/apksigner" ]]; then
    printf 'Android SDK Build Tools 35.0.0 are required. Set ANDROID_HOME to your SDK.\n' >&2
    exit 2
fi

mkdir -p dist
work="$(mktemp -d "$PWD/dist/.local-pair.XXXXXX")"
trap 'rm -rf "$work"' EXIT

PAPERCLIP_MAC_OUTPUT_DIRECTORY="$work/image" ./scripts/build-mac.sh release
./android/gradlew -p android --no-daemon --max-workers=2 :app:assembleDebug :app:lintDebug

plist="$work/image/PaperClip.app/Contents/Info.plist"
mac_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")"
mac_build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist")"
if [[ ! "$mac_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! "$mac_build" =~ ^[1-9][0-9]*$ ]]; then
    printf 'Unexpected Mac version %s (%s).\n' "$mac_version" "$mac_build" >&2
    exit 1
fi

mkdir "$work/packages"
apk="$work/packages/PaperClip-Android.apk"
install -m 644 android/app/build/outputs/apk/debug/app-debug.apk "$apk"
"$tools/apksigner" verify "$apk"
android_package="$("$tools/aapt2" dump badging "$apk" | sed -n '/^package: /p')"
if [[ "$android_package" != *"name='dev.paperclip'"* ||
      "$android_package" != *"versionName='$mac_version'"* ||
      "$android_package" != *"versionCode='$mac_build'"* ]]; then
    printf 'Android package and Mac version do not match.\n%s\nMac %s (%s)\n' \
        "$android_package" "$mac_version" "$mac_build" >&2
    exit 1
fi

ln -s /Applications "$work/image/Applications"
dmg="$work/packages/PaperClip-Mac.dmg"
hdiutil create -quiet -srcfolder "$work/image" -volname PaperClip -format UDZO "$dmg"
hdiutil verify "$dmg"

destination="$PWD/dist/local-$mac_version-$mac_build"
if [[ -e "$destination" ]]; then
    destination="$(mktemp -d "$destination.XXXXXX")"
    rmdir "$destination"
fi
mv "$work/packages" "$destination"
printf '%s\n' "$destination/PaperClip-Mac.dmg" "$destination/PaperClip-Android.apk"
