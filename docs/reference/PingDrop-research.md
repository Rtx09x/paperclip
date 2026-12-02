# PingDrop 1.5.3 research for PaperClip

This is a static feature and architecture map of the Android and macOS release builds. It covers the implementation paths that are visible in those builds. Pairing, reconnection, permission prompts, and feature behavior on real devices still need runtime verification.

## Artifacts

| Artifact | Identity and coverage |
|---|---|
| Android | The supplied APKCube archive contains 27 APKs, including the base APK, arm64 and xhdpi splits, and language splits. REA decoded the base manifest as `com.app.pingdrop`, version 1.5.3, version code 16, minimum Android API 29, target API 36. The base contains one DEX. REA counted 9,123 classes across app and dependencies. |
| macOS | The developer’s macOS 1.5.3 DMG contains a universal Swift executable for arm64 and x86_64, with a minimum macOS version of 14. It bundles Finder sharing, a widget, a camera system extension, and Sparkle for updates. |
| Method | REA decoded the Android manifest, inspected signing and focused Android code, and recovered Swift and Objective-C metadata from the Mac binaries. A broader JADX pass emitted 9,066 Java files and exposed app logic outside the original Android namespace after obfuscation. Mac imports, bundle declarations, and diagnostic strings supplement the recovered type metadata. |

The Android archive’s SHA-256 is `10ec2099d77117eb24adc9d781a32f592b0e6df022c147320d12386d3475006f`. The base APK’s is `cd02883304fd05c65eaf22e444e18623f5b321bce98fb8e9f3c987f26a3252b6`. REA reports a v3 signing block for the base and internally consistent signer declarations across all 27 APKs. Every APK declares the same v2 signer certificate. The APKCube signer has not been matched to a copy pulled from Google Play. The Mac DMG matched the digest published on GitHub and the extracted app passed macOS code-signature verification.

## Reading order

The [implementation traces](PingDrop-implementation-traces.md) cover Mac startup observations, native decompilation, and bytecode fallbacks. The [Android action index](PingDrop-control-actions.md) links to concrete message producers and receivers. The [static inventory](PingDrop-static-inventory.md) contains the full decoded Android component and permission lists, 79 dependency version markers, application-scoped actions and preference namespaces, and the recovered Swift types from the Mac executable and its three extensions. The sections below explain how those parts work together.

## 1. Build and framework stack

| Layer | Android | macOS |
|---|---|---|
| Executable and UI | Kotlin compiled to DEX, with Kotlin coroutines and an R8-obfuscated release. The launcher hosts a Jetpack Compose UI. The APK contains Compose Material 3 1.3.0, AndroidX Activity, Lifecycle, AppCompat and other Jetpack runtime pieces. | Native universal Mach-O built with Swift. SwiftUI supplies the views. AppKit provides menu-bar, windowing, drag and pasteboard integration. Combine, Objective-C runtime interop and Swift concurrency are linked. |
| Discovery, network and crypto | Android NSD and network callbacks, Bluetooth LE through Android Bluetooth APIs, Java sockets and Java crypto. Device pairing storage has an Android Keystore path. | Network.framework, CoreBluetooth, CryptoKit, and separate features that use IOKit and external system capabilities. The main app imports `CBPeripheralManager`. |
| Imaging | CameraX components are bundled at 1.4.2. ML Kit barcode scanning ships its models and native runtime inside the split package. MediaCodec is directly used for video encoding. | CoreImage is linked alongside AVFoundation, CoreMedia, CoreVideo and VideoToolbox. The main binary imports the VideoToolbox decompression session APIs. CoreMediaIO and SystemExtensions support the bundled camera. |
| Platform integration | NotificationListenerService, TelecomManager, AudioManager, MediaSessionManager, Quick Settings TileService, app widgets, MediaStore and the Storage Access Framework. | UserNotifications, App Intents, WidgetKit, EventKit, ServiceManagement and MetricKit are linked. A shared app group appears in the signed entitlement set. |
| Distribution and services | Base APK plus ABI, display-density and locale splits. Play Billing is initialized in the application startup path. Google Mobile Ads, ML Kit, AndroidX WorkManager and DataStore are packaged. Bundled library versions and manifest initializers are cataloged separately from observed feature calls. | Developer-distributed DMG with Sparkle 2.10.0 linked. The Finder share, widget and system camera extension each have their own bundle and executable. |

The observed implementation uses the two operating systems’ native UI and background APIs. Release artifacts provide dependency version markers and binary metadata. They leave the original Gradle and Xcode project configuration, exact build flags, and source organization partly unknown. [Android inventory](PingDrop-static-inventory.md) · [Mac executable metadata](../../.reference/mac-macho.json) · [Mac linked libraries](../../.reference/mac-linked-libraries.txt)

## 2. Startup, processes and lifecycle

**Android startup.** The shipped manifest names a PairIP application wrapper. Its base-context hook calls the license client before the inherited PingDrop application startup. The PingDrop application class initializes diagnostics-related state, app-level state, transfer/review preferences and billing. The launcher applies window configuration, handles the initial and subsequent intents, and mounts the Compose view. Its pause and resume hooks update user-facing lifecycle state. The normal JADX pass missed the launch method. A second pass using a lower-level decompilation mode recovered its startup instructions. [Manifest wrapper](../../.reference/android-decompiled/sources/com/pairip/application/Application.java) · [Application class](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropApplication.java#L29) · [Launcher fallback](../../.reference/android-main-simple.java#L69)

**Android background engine.** On system binding, the notification listener registers application broadcasts, package-change events and a Wi-Fi network callback. The same listener owns discovery, connection state and inbound message dispatch. It can run as a connected-device foreground service. When Android unbinds it, the implementation clears the active callbacks, requests a rebind, stops foreground operation and tears down the current link. File transfer and camera have separate service lifecycles. [Listener binding](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L1354) · [Listener unbinding](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L1466)

**Android entry points.** The launcher, Android share sheet, clipboard and ring tiles, launcher widgets, and phone-side prompt activities each hand work into the listener or specialist service. The manifest also records library-owned receivers, activity declarations and initialization providers, including components for background work and Google services. This is the boundary between Android-owned lifecycle events and PingDrop’s app-defined actions. [Manifest inventory](PingDrop-static-inventory.md)

**Mac host and extensions.** The main bundle declares `LSUIElement` and the camera extension carries its own 1.4.2 version inside the 1.5.3 release. The SwiftUI main application owns the menu-bar state, settings panels, pairing and file/call/camera windows. The Finder share and WidgetKit targets contribute external entry points, and the CoreMediaIO system extension is the camera endpoint visible to other apps. The binary imports ServiceManagement, and recovered settings cover login-item behavior. Exact startup call order on macOS is still open. [Main types](../../.reference/mac-dispatch.json) · [Extension targets](PingDrop-static-inventory.md) · [Signed entitlements](../../.reference/mac-entitlements.plist)

## 3. Runtime topology and order of operations

1. **Bootstrap identity.** The Mac generates and presents a time-limited QR code. The phone validates the shared key, stores link identity and restarts discovery.
2. **Resolve the peer.** Android searches Bonjour and BLE. Network availability and peer addresses determine whether the Wi-Fi route can be used. Cached addresses support reconnect, and stale addresses are discarded when the network changes.
3. **Start the control path.** The listener sends authenticated application messages and dispatches the decoded action. On Android the observed textual envelope carries a Base64 nonce and a Base64 encrypted payload. BLE and Wi-Fi have different delivery constraints. The logs distinguish direct connection, BLE-only fallback, temporary connection-loss grace, intentional disconnect and wake recovery.
4. **Synchronize state.** Status and handshake messages communicate connection and device state. Battery, media state and application data build on the control link. Notification and clipboard integration add device-specific permission and state checks before interacting with system APIs.
5. **Start a data path when needed.** A negotiated file offer or camera session starts a separate Wi-Fi stream. The endpoints manage service lifetime, cancellation, error reporting and cleanup. The camera encoder uses length-framed encrypted video data in the Android send path.
6. **End or recover the session.** A link can be reset through explicit disconnect, loss of the underlying route, Android listener unbinding, sleep or a different pairing. Some operations can resume or retry. Cached peer addresses and live connections have distinct lifetimes in the recovered Mac diagnostics.

[Android crypto and direction dispatch](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L1108) · [Android camera sender](../../.reference/android-decompiled/sources/w6/s.java#L159) · [Mac link diagnostics](../../.reference/mac-strings.txt#L18580)

### Control-message families

| Family | Representative observed actions |
|---|---|
| Link state | Handshake, status, reconnect, address handover, request IP, port announcement, BLE-off state and server shutdown. |
| Notification lifecycle | Dismiss, notification removed, reply, reply result, request missing icons and delete icon. |
| Clipboard and links | Text sync, image sync, sync preference and open URL. |
| File negotiation | Offer, accepted, declined, complete, cancelled and failed. The transfer UI records errors including storage, unavailable peer, timeout and interruption. |
| Live controls | Call state, action and result. Camera request, switch, quality and cancellation. Media request, state and command. Ring and stop-ring. |
| Background integration | Battery reports, calendar reminders, permissions and photo requests. |

This is an action map from manifest, decompiled branches and Mac diagnostics. It is insufficient as a wire compatibility specification. A paired trace would resolve directionality and version behavior for actions whose producers and consumers were only partially recovered.

## 4. Persistence and permission boundaries

| Area | Observed ownership |
|---|---|
| Pairing and endpoint state | Android persists link state, peer identity, timestamps and transport flags in app preferences. Pairing code includes an Android Keystore-backed wrapping path. Separate preferences track the peer address, transport ports and proximity. Mac code exposes persistent port and peer-state identifiers and a stored-key identifier. The backing Mac key store was not confirmed from the identifier alone. |
| Histories, settings and caches | The Mac has separate clipboard, transfer and notification history stores. It also has widget bridge, appearance, notification, camera and diagnostics settings. Android preferences group transfer settings, calls, camera, proximity, ring, media, onboarding and other feature state. The static inventory links each recovered Android namespace to its referencing classes. |
| File output | macOS has sandbox access to Downloads and user-selected locations, with app-scope security bookmarks. Android has a MediaStore Downloads path that marks entries pending until completion and a user-selected document tree path. The Android folder sender walks a document tree and builds a ZIP. Folder receive/extraction is still open. |
| Notification and call access | Android notification-listener access gates observation and notification actions. Android also declares answering calls and changing audio settings. Different applications expose different call and reply actions, and the Mac UI explicitly handles unavailable actions. |
| Platform prompts and permissions | Android declares BLE, camera, notifications and foreground service permissions. The Mac sandbox entitlement set includes client/server networking, Bluetooth, camera, calendars, filesystem scopes and system extension installation. Declarations do not establish that a particular user has granted or enabled the permission. |
| Service boundaries | Play Billing, advertising libraries and the Sparkle updater have their own lifecycle and network dependencies. Android globally permits cleartext traffic at the manifest level. The application link code inspected here uses its own encrypted message format over local transports. The discovery and transfer paths examined here are local; network activity from optional services was not captured. |

[Android namespaces and permissions](PingDrop-static-inventory.md) · [Android receive storage](../../.reference/android-decompiled/sources/t6/r4.java) · [Android folder packaging](../../.reference/android-decompiled/sources/w6/a0.java) · [Mac entitlements](../../.reference/mac-entitlements.plist)

## 5. Pairing details

1. **The Mac presents a QR code.** The Android scanner consumes a JSON object carrying a Base64-encoded 32-byte shared key and optional Mac name and battery fields. The Mac advertises a two-minute pairing window in its UI. The decoded Android path validates key length, saves pairing state, and requests a discovery restart.
2. **Android discovers the Mac.** The Mac declares `_pingdrop._tcp` and imports Network.framework’s Bonjour browser API. Android starts NSD for the corresponding service and also starts a filtered BLE scan. Android’s notification listener coordinates these paths. The Mac binary contains logs for BLE IP exchange, cached addresses, network changes, and reconnecting after wake.
3. **The link carries encrypted application messages.** The Android listener uses AES-GCM and dispatches application actions after decoding. Android code contains a Keystore-backed wrapper for the stored pairing key. The Mac has a replay-guard type, a stored-key identifier, and diagnostic branches for invalid first frames, failed decryption, and completing or replacing a pairing. These are static observations, and the precise replay policy and full key lifecycle warrant separate verification.
4. **Wi-Fi and BLE serve different workloads.** The binaries show routing and retries over BLE for small control messages, address handover, and Wi-Fi availability signals. Mac file-transfer UI explicitly requires Wi-Fi, and its camera can send the initial request over BLE while waiting for the Wi-Fi video path.

Android evidence: [QR scanner](../../.reference/android-decompiled/sources/t6/s0.java#L7757), [pairing storage](../../.reference/android-decompiled/sources/t6/s4.java), [discovery](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L719), [Android package](../../.reference/android-package.json). Mac evidence: [bundle plist](../../.reference/mac-plist.json), [transport diagnostics](../../.reference/mac-strings.txt#L18580), [Swift metadata](../../.reference/mac-dispatch.json).

### BLE roles, setup and handoff

1. **The Mac is the BLE peripheral.** It advertises the PingDrop service and exposes GATT characteristics. Android is the central. It scans for that service, connects as a GATT client and discovers the characteristics.
2. **There is a characteristic for each direction.** Android writes to the Mac without waiting for a GATT write response. To receive from the Mac, Android enables indications on a second characteristic through its client configuration descriptor.
3. **Android adapts chunks to the negotiated MTU.** It requests 512 bytes and uses the MTU actually reported by Android minus three bytes of ATT overhead. The failure path falls back to a 20-byte payload. Those values come from the code. Actual MTU, throughput and latency have not been measured.
4. **BLE helps bootstrap and recover the faster link.** Mac diagnostics show it sending its Wi‑Fi address over a BLE indication, clearing stale addresses when networks change, and retrying some messages over BLE when TCP fails. Wi‑Fi uses Bonjour and TCP. File bytes and webcam video use Wi‑Fi, while BLE can carry a camera request before the video route is available.
5. **Transient disconnects are handled explicitly.** Android has a separate recovery path for GATT status 133 and resumes discovery after eligible disconnects. The Mac logs a four-second debounce after Android unsubscribes and preserves its BLE-active flag if Android resubscribes in that window.

The GATT roles and setup are confirmed statically. Still to measure on a paired phone and Mac are discovery order on a fresh pairing, which message types actually survive a Wi‑Fi outage, reconnection timing during sleep and network changes, and proximity-lock behavior when Bluetooth briefly drops. [Android scan](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L661) · [Android GATT callbacks](../../.reference/android-decompiled/sources/t6/f5.java#L158) · [Mac Wi-Fi handoff](../../.reference/mac-strings.txt#L18666) · [Mac peripheral diagnostics](../../.reference/mac-strings.txt#L18799)

## 6. Feature flows

| Feature | Android side | Mac side and verification gap |
|---|---|---|
| Notifications | A system-granted Notification Listener handles posting and removal. Inbound actions dismiss by notification key and can reply through the original notification’s Android RemoteInput action. The listener also handles icon requests. | Notification server, payload and history types. Icon cache recovery and missing-icon requests appear in diagnostics. App filters, deduplication and behavior across individual Android apps still need to be exercised. |
| Clipboard | A Quick Settings tile opens a foreground activity for clipboard access. Helpers read text and inspect sensitivity metadata. The listener applies received text with ClipboardManager. There is also an image path. | The Mac polls its pasteboard at a logged 500 ms interval and suppresses concealed, transient and autogenerated items. It tracks sent and received text to limit echoes, filters pairing codes, and has different size limits for Wi-Fi and BLE. History and toast controllers are separate. |
| Files and folders | ShareActivity handles single and multiple shares, then hands Android content URIs to the transfer path. FileTransferService queries content metadata and includes AES-GCM chunk operations. Android output helpers use the content resolver. | Menu-bar drop and Finder share feed file offers. Control messages negotiate acceptance before a separate TCP data connection. The receive path handles available disk space, filename containment, empty files, failed writes, and partial-file cleanup. Progress, cancellation, receive confirmation and transfer history are represented separately. Full folder reconstruction and interruption behavior need a test. |
| Phone and app calls | The listener classifies call notifications. The native-call helper calls TelecomManager for answering and ending, and the call controls use AudioManager. App-call action handling relies on capabilities offered by the notification or phone UI. | An incoming or ongoing call card dispatches controls to the phone. The Mac app explicitly says call audio stays on the phone. App-specific answering and speaker, mute, or volume behavior need device and app testing. |
| Camera and photo | A camera foreground service presents start and stop controls. The video encoder uses Android MediaCodec with H.264 and exposes camera and quality selection. The photo activity sends its result through the file-transfer path. | The Mac opens a video listener, has decryption and reconnect branches, renders a preview, and bundles a CoreMediaIO camera system extension and feeder. System extension approval and video-app compatibility need live testing. |
| Ring and find | The Android app has a Ring Mac Quick Settings tile, widget integration and a Stop Ringing receiver. | Separate PhoneRing and MacRinger types and ring-sound settings, plus Siri intents to ring the phone and stop ringing. Silent-mode behavior needs a check on physical hardware. |
| Media and battery | The Android side reads active media sessions through MediaSessionManager with the notification listener identity. Its link handlers also consume battery updates. | Media buttons and Now Playing, phone battery display, battery alerts, and a battery watcher built on macOS power-source APIs. |
| Links and shortcuts | Android has an Open on Mac share activity, full and mini widgets, and a file-picker widget entry point. | Mac App Intents include sending files, opening the clipboard link on the phone, checking phone battery and ringing. Finder sharing is a distinct extension. |
| Auto-lock and reminders | Android handles incoming calendar-reminder actions. Android BLE state contributes to the link status used by the Mac. | AutoLock and calendar reminder types are present. Exactly when lock triggers and how calendar permission and reminder timing behave need runtime checks. |
| Updates, diagnostics and purchases | The manifest declares Google Play Billing and ad-related permissions. App preferences cover health, link state, and feature settings. | Sparkle is bundled. Mac has diagnostics, crash reporting, and entitlement-dependent UI. These findings establish component presence and do not establish when particular services are contacted. |

Android code pointers: [notification and transport listener](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java), [clipboard tile REA trace](../../.reference/android-clipboard-tile.json), [file service REA inventory](../../.reference/android-file-service.json), [camera foreground service](../../.reference/android-decompiled/sources/com/app/pingdrop/link/CameraStreamService.java), [video encoder](../../.reference/android-decompiled/sources/w6/n.java), [telecom helper](../../.reference/android-decompiled/sources/w6/c.java), [media sessions](../../.reference/android-decompiled/sources/w6/f0.java).

Mac evidence: [file-transfer diagnostics](../../.reference/mac-strings.txt#L18300), [call and camera diagnostics](../../.reference/mac-strings.txt#L18870), [Finder share extension](../../.reference/mac-PingDropShare-dispatch.json), [widget extension](../../.reference/mac-PingDropWidget-dispatch.json), [camera extension](../../.reference/mac-com.app.PingDrop.Camera-dispatch.json).

## 7. What this establishes for PaperClip

The first implementation milestone can use PaperClip’s own pairing format, Bonjour service and authenticated local transport. Test pairing, reconnecting and sending a file before expanding the link to clipboard and notifications. Keep file offers separate from streamed bytes so either device can decline or cancel a transfer. Treat Android call controls and Mac virtual camera as independent features with their own permission and hardware tests.

The Android output contains obfuscated names and some incomplete decompilations. The Mac pass recovered metadata and selected static evidence without reconstructing all native function bodies. An end-to-end protocol trace, exact behavior across OS versions and device makers, and runtime inspection of all optional features remain open. No reference application was launched or installed in this pass.

## 8. Verification matrix

| Area | Verified in this pass | What needs a live run or more native tracing |
|---|---|---|
| Packaging and frameworks | Android base and all 27 splits inventoried, main manifest and dependency versions decoded. All four Mac targets inspected for native type metadata, with main bundle dependencies and signing entitlements recorded. | Match the mirror APK certificate against a package pulled from Google Play. Confirm how macOS extension approval behaves on a fresh install. |
| Initial setup and reconnect | Android startup, notification-listener binding/unbinding, QR parsing, NSD/BLE discovery, and selected fallback paths visible in code. Mac bootstrap and recovery types and logs located. | Confirm fresh pairing on actual hardware. Test bringing up Wi-Fi after pairing, sleep/wake, changing networks, Bluetooth toggling, stale pairing and replacing a phone. |
| Files and clipboard | Entry points, negotiation and separated stream, save paths, cleanup, history and clipboard directionality mapped. | Exercise large files, empty files, folders, interrupted streams, destination selection, sensitive clip filtering and loop suppression. |
| Notifications, calls and media | Android listener, notification actions, telecom controls, media session lookup and Mac presentation types located. | Try actionable and dismissed notifications, native and app calls, several Android manufacturers and media players. |
| Camera, ring and other integrations | Camera sender and encoder, Mac video decoding imports and virtual-camera target, ring entry points, widget and shortcut declarations located. | Check video format negotiation and recovery, permission denial, physical audio/ring behavior, shortcut routing, auto-lock timing and calendar freshness. |
| Exact native paths and external traffic | Static binary metadata and selected Android code readings. | Recover more Mac native call paths where metadata is insufficient, and observe updater, billing and advertising network traffic before drawing conclusions about data handling. |
