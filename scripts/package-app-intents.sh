#!/bin/bash
set -euo pipefail

bundle="$1"
sdk_path="$2"
binary_directory="$3"
work="$4"
processor="$(xcrun --find appintentsmetadataprocessor 2>/dev/null)" || {
    printf 'PaperClip Shortcuts metadata requires the full Xcode toolchain.
' >&2
    exit 0
}

build_root="$(cd "$binary_directory/../.." && pwd)"
configuration="$(basename "$binary_directory")"
architecture="$(xcrun lipo -archs "$binary_directory/PaperClip")"
objects="$build_root/Intermediates.noindex/PaperClip.build/$configuration/PaperClip-p.build/Objects-normal/$architecture"
shopt -s nullglob
const_values=("$objects"/*.swiftconstvalues)
if [[ ${#const_values[@]} == 0 || ! -f "$objects/PaperClip.SwiftFileList" ]]; then
    printf 'Swift Build did not produce the inputs for PaperClip’s App Intents metadata.\n' >&2
    exit 1
fi

mkdir -p "$work/intent-resources"
printf '%s\n' "${const_values[@]}" > "$work/intent-values.list"
toolchain_dir="$(dirname "$(dirname "$(dirname "$(xcrun --find swiftc)")")")"
xcode_version="$(xcodebuild -version | awk '/Build version/ { print $NF }')"
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$bundle/Contents/Info.plist")"
resources="$work/intent-resources"
metadata="$resources/Metadata.appintents"
"$processor" \
    --toolchain-dir "$toolchain_dir" --module-name PaperClip \
    --sdk-root "$sdk_path" --xcode-version "$xcode_version" --platform-family macOS \
    --deployment-target 14.0 --bundle-identifier "$bundle_id" --output "$resources" \
    --target-triple "$architecture-apple-macos14.0" --binary-file "$binary_directory/PaperClip" \
    --dependency-file "$objects/PaperClip_dependency_info.dat" \
    --source-file-list "$objects/PaperClip.SwiftFileList" \
    --swift-const-vals-list "$work/intent-values.list" --compile-time-extraction \
    --deployment-aware-processing --no-app-shortcuts-localization
if [[ ! -s "$metadata/extract.actionsdata" ]]; then
    printf 'App Intents extraction produced no PaperClip actions.\n' >&2
    exit 1
fi

ditto "$resources" "$bundle/Contents/Resources"
