# PaperClip

PaperClip connects a Mac and an Android phone on the local network. The Mac companion lives in the notch, and Android can receive work in the background and send from system Share.

## Build

- **macOS 14+**. With Apple Command Line Tools or Xcode selected, run `./scripts/build-mac.sh`. Launch `dist/PaperClip.app`. This is an ad-hoc signed local build.
- **Android 9+**. With JDK 17+ and the Android SDK configured, run `./android/gradlew -p android :app:assembleDebug`. Install `android/app/build/outputs/apk/debug/app-debug.apk` on a test phone. The project uses SDK 35 and the checked-in Gradle wrapper.

Run `./android/gradlew -p android :app:lintDebug` for the Android static checks. The [host link check](scripts/verify-link.sh) uses JDK 17+, `kotlinc`, Python 3, and macOS Command Line Tools to exercise the real Swift and Kotlin framing implementations. The harness uses temporary pairing data.

## Use it

1. Open PaperClip on both devices while they are on the same Wi-Fi. Scan the QR in Mac Devices, or paste the complete pairing address into Android. Grant connection and feature permissions on the devices where you want them.
2. On Android, share a file to **Send to Mac**. On Mac, drag a file to the notch or choose **Send to Phone with PaperClip** from Finder’s Services. New configurations accept a paired device’s files automatically. Each device can switch to asking first.
3. Hover over the Mac notch to open it. Move two fingers down to advance, or up to collapse. The phone page shows battery on the right, and the Ring phone action becomes Stop ringing while it is active. Use right-click for Settings, History, and Quit. When another notch utility is installed, run one at a time so they do not compete for pointer events.
4. Turn on Wi-Fi-only features such as clipboard, notification mirroring, or media in Settings. Android Automatic clipboard mode works while Android grants the focused PaperClip window access to the clipboard. In Android apps that expose text-selection actions, select an HTTP(S) link and choose **Open on Mac**. Bluetooth can be enabled separately on both sides for supported small actions when Wi-Fi is unavailable.

Receive files go to Downloads/PaperClip by default where the platform allows it. A selected receive folder can contain a `Send` subfolder for automatic outgoing copies. Android requires an explicitly selected folder to watch the outbox. The source files stay in place.

The Mac Notch settings include an opt-in replacement for the macOS sound and brightness overlays. macOS Accessibility approval is needed before PaperClip can handle supported keys. A device or key that PaperClip cannot handle retains the native overlay. A locally rebuilt app may also ask you to authorize access to its existing pairing in Keychain.

Calendar can show optional weather from a city you select. It sends the city search and coordinates to Open-Meteo only when you enable and use the feature.

## Current validation

- Swift and Kotlin successfully interoperated for pairing, ping, saved trust, and reconnect. Host checks also exercised rejected pairing attempts, malformed records, and bounded BLE framing.
- The Android emulator installed and ran the app. The actual Mac app and emulator paired using the emulator's host route. Transfers through Finder Services and the Android picker completed in both directions with identical bytes.
- The Mac and a Samsung Galaxy M35 paired over the local network. The Samsung reconnected after the Mac app quit and reopened. The final build automatically accepted a 2 MiB file on each device, and both files matched the original bytes.
- The native Mac notch was exercised on the built-in display. Its pointer target occupies the 156-point cutout width. Simulated pointer and scroll events in the cutout opened it, moved to the next page and returned it to rest. Planned system-key routing passed a dry run. Physical trackpad feel, haptics and the hardware key permissions flow still need hands-on verification.
- The Samsung did not complete Bluetooth-only reconnection in the hardware check. Phone-specific notification and calling permissions, trackpad feel, and day-long battery impact remain unverified. Cellular call controls depend on Android permissions. Dial actions open Android's system dialer for confirmation.
- Local Mac Now Playing currently integrates with Apple Music. Webcam as a system camera, system-wide media, lock-screen widgets, native Shortcuts discovery, and other platform-specific parity work remain open. Hands-free audio routing is experimental and requires a separate system Bluetooth pairing.

[Build contract](BUILD-SPEC.md)
