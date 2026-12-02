#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

scratch="$(mktemp -d "${TMPDIR:-/tmp}/paperclip-notch-check.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
sources="Sources/PaperClip/Notch"

swiftc -parse-as-library "$sources/NotchDesign.swift" "$sources/NotchScrollGesture.swift" \
    "$sources/NotchModels.swift" "$sources/NotchTransients.swift" "$sources/NotchActivityState.swift" "$sources/NotchStripTransition.swift" \
    Sources/PaperClip/Weather/WeatherStore.swift Sources/PaperClip/Weather/OpenMeteo.swift \
    Sources/PaperClip/SystemActivities/SystemKeyAccess.swift Sources/PaperClip/SystemActivities/SystemPlaybackKeys.swift \
    scripts/notch-check/MotionCheck.swift -o "$scratch/NotchMotionCheck"
"$scratch/NotchMotionCheck"
