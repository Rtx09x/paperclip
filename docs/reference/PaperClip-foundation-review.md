# Foundation review

## Bridgey

Reviewed main commit `33a398c54344146b85f37da33fabdc5abd696569`. Main contains unreleased 0.6 work, so the source and the downloadable 0.5 build should be evaluated separately. This is a source review with local build checks. It does not establish physical-device behavior, sustained throughput, memory use, or a complete security assessment.

| Area | Assessment |
|---|---|
| Useful foundation | Native SwiftUI and Kotlin/Compose, split discovery code, shared protocol documentation and cross-language crypto vectors. Trust storage, bounded frames, acknowledgements, cancellation, hash checks and partial-file cleanup already have implementations. The tests cover concrete cases including malformed messages and interrupted transfers. |
| Where complexity lives | Android's PairingCoordinator is 1,861 lines and Mac's Pairing.swift is 2,417. Those files combine transport setup, pairing, status, clipboard, calls, notifications and transfers. Untangling feature lifetime from the connection will matter if disabled functions should stop all of their feature-specific work. |
| Idle behavior | The Mac schedules a heartbeat every ten seconds and calls battery publishing and media refresh from the same callback. Android uses a ten-second socket read timeout for its idle heartbeat path. This is a different policy from the proposed 30-minute, bounded-retry model and would need changing. |
| Bulk transfer | Android reads a selected file once to hash it and again to send it. It sends encrypted 24 KiB chunks as messages on the same application session. Receiver integrity and cleanup are useful, but transfer performance and control responsiveness under load are unmeasured. Separate bulk transfer and durable outbox behavior remain work. |
| Receive behavior | The Android handler currently accepts a valid offer and creates an item in Downloads/Bridgey. The proposed trusted-peer Ask or Auto-accept choice and custom destination require changes. |
| Transport scope | Current clients use TCP with application-layer encryption. Upstream documents the limits of its current security model. BLE fallback remains on the roadmap. Webcam and Mac call audio would need their own implementation or a separate reusable component. |

[Bridgey source at reviewed commit](https://github.com/singeol/bridgey/tree/33a398c54344146b85f37da33fabdc5abd696569) · [Security model](https://github.com/singeol/bridgey/blob/33a398c54344146b85f37da33fabdc5abd696569/SECURITY.md) · [Android coordinator](https://github.com/singeol/bridgey/blob/33a398c54344146b85f37da33fabdc5abd696569/android/app/src/main/java/dev/bridgey/android/PairingCoordinator.kt) · [Mac coordinator](https://github.com/singeol/bridgey/blob/33a398c54344146b85f37da33fabdc5abd696569/macos/Sources/BridgeyMac/Pairing.swift)

## Notch candidates

| Candidate | Fit |
|---|---|
| DynamicNotchKit, MIT | Lightweight reuse candidate. The Swift package gives us a nonactivating AppKit panel, SwiftUI content, compact and expanded states, hover behavior and a notchless fallback. The source responds to display changes. Evaluate interaction, click-through, drag and drop, fullscreen, and coexistence with another notch app on the actual Mac. |
| TopNotch, MIT | A useful focused reference for a working file shelf, drop interactions and menu-bar lifecycle. It also ships media, notes and a timer, which need not be part of our surface. |
| ILoveNotch, MIT | A broader native reference for file shelves, activity presentation and Android sharing. A full utility includes considerably more code and behavior than a panel component. |
| boring.notch, GPL-3.0 | Established full notch utility. Its license choice is relevant if we decide to reuse its code in a public build. |

[DynamicNotchKit](https://github.com/MrKai77/DynamicNotchKit) · [TopNotch](https://github.com/techuila/top-notch) · [ILoveNotch](https://github.com/niyamvora/ILoveNotch) · [boring.notch license](https://github.com/TheBoredTeam/boring.notch/blob/main/LICENSE)

## Decision status

Bridgey is a credible source of reusable components. A whole-app fork remains open pending the product principles and an assessment of how much of its connection and transfer architecture would remain. DynamicNotchKit is the leading notch component candidate. The proposed QR action-code idea is dropped. Optional physical Tap to Send remains a separate hardware experiment.

## Local checks

- Bridgey's Mac app target compiled and produced a binary using the installed macOS 26.5 SDK. The default SDK run hit a missing SwiftUI macro plugin. The alternate SDK reached the test target, which could not import XCTest on this Command Line Tools installation. No passing Bridgey suite is claimed.
- DynamicNotchKit's local test build hit the missing SwiftUI macro plugin for `@Entry`. The source review remains useful, but an integration build and runtime interaction check are open.
- The source check did not install the Android candidate or run Android tests. No Android SDK was available at the checked local installation paths. No upstream code was changed.
