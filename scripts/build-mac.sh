#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

configuration="${1:-release}"
output_directory="${PAPERCLIP_MAC_OUTPUT_DIRECTORY:-$PWD/dist}"
bundle="$output_directory/PaperClip.app"
info_plist=Packaging/macOS-Info.plist
case "${2:-}" in
    "") ;;
    notch)
        bundle="$output_directory/PaperClip Notch.app"
        info_plist=Packaging/macOS-Notch-Info.plist
        ;;
    *) printf 'Usage: %s [release|debug] [notch]\n' "$0" >&2; exit 2 ;;
esac
camera_enabled="${PAPERCLIP_ENABLE_CAMERA:-0}"
if [[ "$camera_enabled" == 1 && ( -z "${PAPERCLIP_SIGNING_IDENTITY:-}" || -n "${2:-}" ) ]]; then
    printf 'PaperClip Camera needs an Apple signing identity and the full companion build.\n' >&2
    exit 2
fi
sdk_path="$(xcrun --sdk macosx --show-sdk-path)"
sdk_version="$(xcrun --sdk macosx --show-sdk-version)"
build_jobs="${PAPERCLIP_BUILD_JOBS:-2}"
if [[ ! "$build_jobs" =~ ^[1-9][0-9]*$ ]]; then
    printf 'PAPERCLIP_BUILD_JOBS must be a positive integer.\n' >&2
    exit 2
fi
# Swift Build can otherwise stamp the deployment target as the SDK version,
# which opts native controls into the old macOS appearance.
swift build --jobs "$build_jobs" --configuration "$configuration" --product PaperClip --sdk "$sdk_path" \
    -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$sdk_version"
binary_directory="$(swift build --configuration "$configuration" --sdk "$sdk_path" --show-bin-path)"
linked_sdk="$(xcrun vtool -show-build "$binary_directory/PaperClip" | awk '$1 == "sdk" { print $2; exit }')"
if [[ "$linked_sdk" != "$sdk_version" ]]; then
    printf 'The executable SDK is %s, expected %s. Refusing to package compatibility styling.\n' "$linked_sdk" "$sdk_version" >&2
    exit 1
fi
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
swift Packaging/StopRunningBundle.swift "$bundle"
icon_work="$(mktemp -d -t paperclip-icon)"
trap 'rm -rf "$icon_work"' EXIT
# Keep Accessibility and Keychain grants across local updates.
installed=/Applications/PaperClip.app
explicit_identity="${PAPERCLIP_SIGNING_IDENTITY:-}"
if [[ -z "${2:-}" && -d "$installed" && -z "${PAPERCLIP_SIGNING_IDENTITY:-}" ]] &&
   codesign -dv --verbose=4 "$installed" 2>&1 | grep '^TeamIdentifier=' | grep -qv '=not set$'; then
    codesign -d --extract-certificates="$icon_work/signing-cert-" "$installed"
    PAPERCLIP_SIGNING_IDENTITY="$(shasum -a 1 "$icon_work/signing-cert-0" | awk '{print $1}')"
    export PAPERCLIP_SIGNING_IDENTITY
fi
mkdir "$icon_work/PaperClip.iconset"
clip_path=$(xmllint --xpath 'string(//*[local-name()="path"][@transform]/@d)' Packaging/Tide.svg)
[[ -n "$clip_path" ]]
printf '<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="16 8 584 584"><path d="%s"/></svg>' "$clip_path" > "$icon_work/mark.svg"
sips -s format png "$icon_work/mark.svg" --out "$bundle/Contents/Resources/PaperClipMark.png" >/dev/null
sips -s format png Packaging/Tide.svg --out "$icon_work/tide.png" >/dev/null
for side in 16 32 128 256 512; do
    for scale in 1 2; do
        pixels=$((side * scale))
        suffix=""
        if [ "$scale" = 2 ]; then suffix="@2x"; fi
        sips -z "$pixels" "$pixels" "$icon_work/tide.png" --out "$icon_work/PaperClip.iconset/icon_${side}x${side}${suffix}.png" >/dev/null
    done
done
iconutil --convert icns --output "$bundle/Contents/Resources/PaperClipTide.icns" "$icon_work/PaperClip.iconset"
install -m 755 "$binary_directory/PaperClip" "$bundle/Contents/MacOS/PaperClip"
install -m 644 "$info_plist" "$bundle/Contents/Info.plist"
install -m 644 android/app/src/main/res/drawable-nodpi/buy_me_a_coffee.png "$bundle/Contents/Resources/BuyMeACoffee.png"
install -m 644 Vendor/DynamicLanding/LICENSE "$bundle/Contents/Resources/DynamicLanding-LICENSE.txt"
./scripts/build-media-remote.sh "$bundle" "$sdk_path" "$sdk_version"
rm -rf "$bundle/Contents/Resources/Metadata.appintents" "$bundle/Contents/PlugIns/PhoneWidget.appex" \
    "$bundle/Contents/Library/SystemExtensions/dev.paperclip.companion.camera.systemextension"
rm -f "$bundle/Contents/embedded.provisionprofile"
if [[ -z "${2:-}" && "${PAPERCLIP_ENABLE_SHORTCUTS:-0}" == 1 ]]; then
    bash scripts/package-app-intents.sh "$bundle" "$sdk_path" "$binary_directory" "$icon_work"
fi
if [[ -n "${PAPERCLIP_SIGNING_IDENTITY:-}" ]]; then
    codesign --force --sign "$PAPERCLIP_SIGNING_IDENTITY" "$bundle/Contents/Frameworks/MediaRemoteAdapter.framework"
    if [[ "$camera_enabled" == 1 ]]; then
        bash scripts/package-camera-extension.sh "$bundle" "$sdk_path" "$icon_work" "$PAPERCLIP_SIGNING_IDENTITY"
        codesign --force --options runtime --timestamp --sign "$PAPERCLIP_SIGNING_IDENTITY" \
            --entitlements "$icon_work/camera-host.entitlements" "$bundle"
    else
        codesign --force --sign "$PAPERCLIP_SIGNING_IDENTITY" "$bundle"
    fi
else
    ./scripts/sign-mac-local.py "$bundle/Contents/Frameworks/MediaRemoteAdapter.framework" "$bundle"
fi
codesign --verify --strict --deep "$bundle"
if [[ -z "$explicit_identity" && -z "${2:-}" && -d "$installed" ]]; then
    requirement="$(codesign -dr - "$installed" 2>&1 | sed -n 's/^designated => //p')"
    [[ -n "$requirement" ]] && codesign --verify -R="$requirement" "$bundle" || {
        echo 'Signing requirement changed. Check PAPERCLIP_SIGNING_IDENTITY before updating.' >&2
        exit 1
    }
fi
printf '%s\n' "$bundle"
