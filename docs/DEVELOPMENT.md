# Working on PaperClip

| Directory | Responsibility |
| --- | --- |
| `Sources/PaperClip/` | Mac application, notch, settings, and companion services |
| `android/app/` | Android application, system integrations, and sharing |
| `Vendor/` | Bundled notch geometry and Mac media adapter, with upstream notices |
| `Packaging/` and `scripts/` | App bundles, icons, signing, and host checks |

Follow the [build instructions](../README.md#build-locally) first. Set Android’s SDK path with Android Studio’s local configuration or the Android SDK environment variables. The Gradle wrapper is included.

## Check a change

- **Notch motion** — run `./scripts/verify-notch.sh` on macOS.
- **Device protocol** — run `./scripts/verify-link.sh` with JDK 17+, kotlinc, Python 3, and Apple Command Line Tools available.
- **Android** — run `./android/gradlew -p android :app:lintDebug`.
- **Paired local build** — run `./scripts/build-local-pair.sh` to create a matching DMG and debug-signed APK under `dist/`. This also checks package signatures and runs Android lint.

The Mac build defaults to two concurrent jobs. Set `PAPERCLIP_BUILD_JOBS` to change that. Use the packaging script to run the full app with its bundled media helper and artwork.

## Distribution

Keep release keystores, passwords, and machine-specific SDK settings outside Git. Android updates require the same signing identity as the installed app. Moving a device from debug to release signing requires removing the debug install first, which clears app data.

Local Mac signing supports testing and permission persistence. Public Mac distribution requires a Developer ID signature and notarization. On Android, verify the release APK with the SDK’s `apksigner verify --verbose --print-certs` and test the actual install route with Play Protect enabled. Notification listener access can affect sideload installation.

See the [build specification](BUILD-SPEC.md) for product behavior and the [Mac delivery notes](MAC-DELIVERY.md) for historical engineering and device checks.

## Website

From `website/`, run `bun install --frozen-lockfile` and `bun run dev`. The launch film and its poster live in `website/public/media/`. Changes to the website on main deploy to [GitHub Pages](https://rtx09x.github.io/paperclip/) automatically.
