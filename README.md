<img src="docs/assets/paperclip-header.svg" width="100%" alt="PaperClip">

Music and calendar in your MacBook notch. Share files, links, and clipboard items with Android.

[![Download for Mac — Apple silicon, DMG](docs/assets/download-mac.svg)](https://github.com/Rtx09x/paperclip/releases/latest/download/PaperClip-Mac.dmg)
[![Download for Android — Android 9+, APK](docs/assets/download-android.svg)](https://github.com/Rtx09x/paperclip/releases/latest/download/PaperClip-Android.apk)

[![Watch the PaperClip launch film](website/public/media/launch-poster.jpg)](https://rtx09x.github.io/paperclip/#cinema-stage)

[Explore the website](https://rtx09x.github.io/paperclip/) · [Installation notes](https://github.com/Rtx09x/paperclip/releases/latest)

**Start on the Mac.** Hover over the notch to see what’s playing, check your calendar, or start a timer. Swipe down with two fingers to change pages and swipe up to close. The Mac app works on its own. Pairing adds shortcuts like ringing your phone and taking a photo directly to the Mac clipboard.

## Across devices

| When you want to… | On your device |
| --- | --- |
| Send a file to Android | Drag it from Finder onto the notch. Transfers use Wi-Fi and can queue while the phone is offline. |
| Send a file to the Mac | Use Android’s Share menu and choose **Send to Mac**. |
| Paste an Android image on the Mac | Share the image to **Copy to Mac**, then paste it on the Mac. |
| Open a link on the other screen | Drop a link onto the Mac notch, or select a link in a supported Android app and choose **Open on Mac**. |
| See who’s calling | Enable call controls and notification access on Android. The notch shows the actions the phone offers. Call audio stays on the phone. |

Bluetooth can carry supported smaller actions, including clipboard sharing, music controls, ringing, and compressed photos. Use Wi-Fi for ordinary file transfers.

## First use

1. Open PaperClip on the Mac. Choose **Start** in the notch and grant access for the features you want. Right-click the notch any time to reopen Settings.
2. To connect Android, put both devices on the same Wi-Fi. Choose **Pair a Phone** on the Mac and scan its QR code from PaperClip on Android. You can also enter the full pairing address.
3. Open **Settings → Help → Quick Guide** on Android for shortcuts. For **Control–Command–V** to fetch clipboard content from an unlocked Android 13+ phone, follow the guide’s clipboard, direct-opening, and Mac Accessibility setup.

## Build locally

PaperClip runs on **macOS 14+** and **Android 9+**. Build the Mac app on macOS 15+ with Apple Command Line Tools or Xcode selected. For Android, configure JDK 17+ and Android SDK 35. Run these commands from the repository root.

~~~sh
# Mac
./scripts/build-mac.sh
open dist/PaperClip.app

# Android
./android/gradlew -p android :app:assembleDebug
~~~

The Android APK is written to `android/app/build/outputs/apk/debug/app-debug.apk`. See the [development guide](docs/DEVELOPMENT.md) for validation, paired builds, and signing.

## Privacy and permissions

Pair only the devices you want to share with. Enable Calendar for events, Accessibility for supported hardware-key overlays, and Android notification access for mirroring. The optional Mac visualizer reduces system audio to five levels in memory. Weather sends your chosen city search and coordinates to Open-Meteo.

## Support

<a href="https://buymeacoffee.com/rtx09x"><img src="android/app/src/main/res/drawable-nodpi/buy_me_a_coffee.png" width="160" alt="Buy me a coffee"></a>

## License

PaperClip’s original code and documentation are available under the [MIT License](LICENSE).

Third-party components and artwork retain their own terms. See the notices for [DynamicLanding](Vendor/DynamicLanding/LICENSE), [MediaRemoteAdapter](Vendor/MediaRemoteAdapter/LICENSE), and the Font Awesome Pro glyph used in the [PaperClip icon](Packaging/Tide.svg). The Buy Me a Coffee badge belongs to its respective owner.
