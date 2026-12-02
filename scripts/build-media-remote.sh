#!/bin/bash
set -euo pipefail

bundle="${1:?Pass an absolute app bundle path}"
sdk_path="${2:-$(xcrun --sdk macosx --show-sdk-path)}"
sdk_version="${3:-$(xcrun --sdk macosx --show-sdk-version)}"
repo="$(cd "$(dirname "$0")/.." && pwd)"
vendor="$repo/Vendor/MediaRemoteAdapter"
framework="$bundle/Contents/Frameworks/MediaRemoteAdapter.framework"
resources="$bundle/Contents/Resources/MediaRemoteAdapter"
version="$framework/Versions/A"

mkdir -p "$version/Resources" "$resources"
xcrun --sdk macosx clang -dynamiclib -O2 -fobjc-arc -fvisibility=default \
    -arch arm64 -arch x86_64 -isysroot "$sdk_path" -mmacosx-version-min=14.0 \
    -Wl,-platform_version,macos,14.0,"$sdk_version" \
    -Wl,-install_name,@rpath/MediaRemoteAdapter.framework/Versions/A/MediaRemoteAdapter \
    -I "$vendor/include" -I "$vendor/src" \
    -framework Foundation -framework AppKit -framework UniformTypeIdentifiers \
    "$vendor"/src/adapter/*.m "$vendor"/src/private/*.m "$vendor"/src/utility/*.m \
    "$repo/Packaging/MediaStreamLifetime.m" -o "$version/MediaRemoteAdapter"

cat > "$version/Resources/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>MediaRemoteAdapter</string>
    <key>CFBundleIdentifier</key>
    <string>com.vandenbe.MediaRemoteAdapter</string>
    <key>CFBundleName</key>
    <string>MediaRemoteAdapter</string>
    <key>CFBundlePackageType</key>
    <string>FMWK</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>0.1.0</string>
</dict>
</plist>
PLIST

ln -sfn A "$framework/Versions/Current"
ln -sfn Versions/Current/Resources "$framework/Resources"
ln -sfn Versions/Current/MediaRemoteAdapter "$framework/MediaRemoteAdapter"
install -m 644 "$vendor/bin/mediaremote-adapter.pl" "$resources/mediaremote-adapter.pl"
install -m 644 "$vendor/LICENSE" "$resources/LICENSE"
codesign --force --sign - "$framework"
codesign --verify --strict "$framework"
