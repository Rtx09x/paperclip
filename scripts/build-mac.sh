#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

configuration="${1:-release}"
swift build --configuration "$configuration" --product PaperClip
binary_directory="$(swift build --configuration "$configuration" --show-bin-path)"
bundle="$PWD/dist/PaperClip.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
icon_work="$(mktemp -d -t paperclip-icon)"
trap 'rm -rf "$icon_work"' EXIT
mkdir "$icon_work/PaperClip.iconset"
swift Packaging/DrawIcon.swift "$icon_work/PaperClip.iconset"
iconutil --convert icns --output "$bundle/Contents/Resources/PaperClip.icns" "$icon_work/PaperClip.iconset"
install -m 755 "$binary_directory/PaperClip" "$bundle/Contents/MacOS/PaperClip"
install -m 644 Packaging/macOS-Info.plist "$bundle/Contents/Info.plist"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
printf '%s\n' "$bundle"
