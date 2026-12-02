#!/bin/bash
set -euo pipefail

bundle="$1"
sdk_path="$2"
work="$3"
identity="$4"
team_id="$(codesign -dvv "$bundle/Contents/Frameworks/MediaRemoteAdapter.framework" 2>&1 |
    awk -F= '$1 == "TeamIdentifier" { print $2 }')"
if [[ ! "$team_id" =~ ^[A-Z0-9]{10}$ ]]; then
    printf 'PaperClip Camera requires an Apple signing identity with a Team ID.\n' >&2
    exit 1
fi

extension_id=dev.paperclip.companion.camera
app_group="$team_id.$extension_id"
extension="$work/$extension_id.systemextension"
host_plist="$bundle/Contents/Info.plist"
extension_plist="$extension/Contents/Info.plist"
host_entitlements="$work/camera-host.entitlements"
extension_entitlements="$work/camera.entitlements"
mkdir -p "$extension/Contents/MacOS"
install -m 644 Packaging/Camera/Info.plist "$extension_plist"
for key in CFBundleShortVersionString CFBundleVersion; do
    value="$(plutil -extract "$key" raw "$host_plist")"
    plutil -insert "$key" -string "$value" "$extension_plist"
done
plutil -insert PaperClipCameraTeamID -string "$team_id" "$extension_plist"
plutil -insert CMIOExtension -json "{\"CMIOExtensionMachServiceName\":\"$app_group.extension\"}" "$extension_plist"

plutil -create xml1 "$host_entitlements"
plutil -insert 'com\.apple\.security\.application-groups' -json "[\"$app_group\"]" "$host_entitlements"
cp "$host_entitlements" "$extension_entitlements"
plutil -insert 'com\.apple\.security\.app-sandbox' -bool YES "$extension_entitlements"
plutil -insert 'com\.apple\.developer\.system-extension\.install' -bool YES "$host_entitlements"

if [[ -n "${PAPERCLIP_CAMERA_PROVISIONING_PROFILE:-}" ]]; then
    install -m 644 "$PAPERCLIP_CAMERA_PROVISIONING_PROFILE" "$extension/Contents/embedded.provisionprofile"
fi
if [[ -n "${PAPERCLIP_HOST_PROVISIONING_PROFILE:-}" ]]; then
    install -m 644 "$PAPERCLIP_HOST_PROVISIONING_PROFILE" "$bundle/Contents/embedded.provisionprofile"
fi
xcrun swiftc -swift-version 6 -application-extension -O -sdk "$sdk_path" \
    -target "$(uname -m)-apple-macosx14.0" -module-name PaperClipCamera \
    Packaging/Camera/main.swift -o "$extension/Contents/MacOS/PaperClipCamera"

codesign --force --options runtime --timestamp --sign "$identity" --entitlements "$extension_entitlements" "$extension"
mkdir -p "$bundle/Contents/Library/SystemExtensions"
mv "$extension" "$bundle/Contents/Library/SystemExtensions/"
