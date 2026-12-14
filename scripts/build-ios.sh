#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/rust-env.sh
case "${1:-device}" in
    device) sdk=iphoneos; target=aarch64-apple-ios; swift_target=arm64-apple-ios17.0 ;;
    simulator) sdk=iphonesimulator; target=aarch64-apple-ios-sim; swift_target=arm64-apple-ios17.0-simulator ;;
    *) echo "Usage: build-ios.sh [device|simulator]" >&2; exit 2 ;;
esac
export IPHONEOS_DEPLOYMENT_TARGET=17.0
cargo build --locked --release --manifest-path core/Cargo.toml --target "$target"
mkdir -p "dist/$sdk"
work="$(mktemp -d "$PWD/dist/$sdk/build.XXXXXX")"
trap 'rm -rf "$work"' EXIT
app="$work/PaperClip.app"
mkdir -p "$app"
cp ios/Info.plist "$app/"
/usr/libexec/PlistBuddy -c "Add :CFBundleSupportedPlatforms array" "$app/Info.plist"
if [[ "$sdk" == iphonesimulator ]]; then platform=iPhoneSimulator; else platform=iPhoneOS; fi
/usr/libexec/PlistBuddy -c "Add :CFBundleSupportedPlatforms:0 string $platform" "$app/Info.plist"
sips -s format png Packaging/Tide.svg --out "$work/mark.png" >/dev/null
for size in 120 152 167 180; do
    sips -z "$size" "$size" "$work/mark.png" --out "$app/Icon$size.png" >/dev/null
done
xcrun --sdk "$sdk" swiftc -sdk "$(xcrun --sdk "$sdk" --show-sdk-path)" -target "$swift_target" \
    -I core/include -parse-as-library -O -j2 Sources/PaperClip/Devices/*.swift ios/PaperClip.swift \
    "core/target/$target/release/libpaperclip_core.a" -o "$app/PaperClip"
if [[ "$sdk" == iphonesimulator ]]; then
    codesign --force -s - "$app"
elif [[ -n "${PAPERCLIP_IOS_PROFILE:-}${PAPERCLIP_IOS_IDENTITY:-}" ]]; then
    : "${PAPERCLIP_IOS_PROFILE:?Supply the mobile provisioning profile for dev.paperclip.mobile}"
    : "${PAPERCLIP_IOS_IDENTITY:?Supply the matching Apple Development identity}"
    security cms -D -i "$PAPERCLIP_IOS_PROFILE" > "$work/profile.plist"
    python3 - "$work" <<'PY'
import pathlib, plistlib, sys
work = pathlib.Path(sys.argv[1])
profile = plistlib.loads((work / "profile.plist").read_bytes())
bundle = plistlib.loads((work / "PaperClip.app/Info.plist").read_bytes())["CFBundleIdentifier"]
identifier = profile["ApplicationIdentifierPrefix"][0] + "." + bundle
allowed = profile["Entitlements"]["application-identifier"]
if not (allowed == identifier or allowed.endswith("*") and identifier.startswith(allowed[:-1])):
    sys.exit("Profile is for another app")
entitlements = {
    "application-identifier": identifier,
    "com.apple.developer.team-identifier": profile["TeamIdentifier"][0],
    "keychain-access-groups": [identifier],
    "get-task-allow": profile["Entitlements"].get("get-task-allow", False),
}
(work / "signing.plist").write_bytes(plistlib.dumps(entitlements))
PY
    cp "$PAPERCLIP_IOS_PROFILE" "$app/embedded.mobileprovision"
    codesign --force -s "$PAPERCLIP_IOS_IDENTITY" --entitlements "$work/signing.plist" "$app"
    codesign --verify --strict "$app"
else
    echo "Unsigned iOS build. A provisioning profile and signing identity are required for installation." >&2
fi
# Replace only this script's generated bundle. Never mix signed and unsigned contents.
if [[ -e "dist/$sdk/PaperClip.app" ]]; then mv "dist/$sdk/PaperClip.app" "$work/old.app"; fi
mv "$app" "dist/$sdk/PaperClip.app"
echo "dist/$sdk/PaperClip.app"
