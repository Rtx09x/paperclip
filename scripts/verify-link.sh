#!/bin/bash
# Requires macOS, Swift, Python 3, Java 17+, and the Kotlin JVM compiler.
set -euo pipefail
cd "$(dirname "$0")/.."

java="${JAVA_HOME:+$JAVA_HOME/bin/}java"
kotlin="${KOTLINC:-kotlinc}"
sources="Sources/PaperClip/Connection"
harness="scripts/link-check"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/paperclip-link-check.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT

# The test must never open the app's real credential. Use a separate service per run.
isolated_service="PaperClip test credential $(uuidgen)"
cp "$sources"/*.swift "$scratch"
sed -i '' "s/PaperClip paired Android device/$isolated_service/" "$scratch/LinkIdentity.swift"
rg -Fq "$isolated_service" "$scratch/LinkIdentity.swift"

if [[ -n "${ANDROID_JSON_JAR:-}" ]]; then
    cp "$ANDROID_JSON_JAR" "$scratch/android-json.jar"
else
    curl -fsSL --max-time 30 \
        https://repo.maven.apache.org/maven2/com/vaadin/external/google/android-json/0.0.20131108.vaadin1/android-json-0.0.20131108.vaadin1.jar \
        -o "$scratch/android-json.jar"
fi
swiftc "$scratch"/*.swift Sources/PaperClip/Transfers/*.swift "$harness/LinkCheck.swift" -o "$scratch/MacLinkCheck"
"$scratch/MacLinkCheck" --check-bluetooth-stream
"$kotlin" -jvm-target 17 -include-runtime -cp "$scratch/android-json.jar" -d "$scratch/peer.jar" \
    "$harness/LinkCheck.kt" android/app/src/main/java/dev/paperclip/connection/{SecureFrames,PeerLANHint,BluetoothPayloads}.kt
python3 "$harness/check.py" "$scratch" "$java"
