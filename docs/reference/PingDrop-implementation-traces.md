# PingDrop 1.5.3 implementation traces

This supplements the [architecture report](PingDrop-research.md), the [static inventory](PingDrop-static-inventory.md) and the [Android control-action index](PingDrop-control-actions.md). The control-action index points to literal producer and receiver sites identified in Android and lists the fields visibly consumed by the main receiver.

## Mac startup observed on this machine

The signed reference app launched from its extracted bundle. The process had TCP listeners on 8080 and 8082. A local Bonjour browse returned `_pingdrop._tcp.local.`, and a service lookup resolved the advertised endpoint to **8080**. That verifies local publication and binding on this machine. It does not identify the purpose of the second listener by itself or establish that these ports are invariant. The test process was stopped after the observation. [Listening sockets](../../.reference/mac-runtime/sockets.txt) · [Bundle configuration](../../.reference/mac-plist.json)

## Android bootstrap and control messages

- Pairing stores the QR-supplied key and counterpart name before restarting discovery. Bonjour resolution and BLE scanning can both supply a path toward the same peer.
- Android’s BLE callback subscribes to indications and maintains an incoming buffer per link. It extracts complete messages using a frame terminator and preserves the unconsumed tail. The parser also has a maximum buffered-length path. Authenticated data is decoded before routing to the feature handlers, and the observed address of the successfully recognized Mac can then be retained for future scans.
- The control sender attaches device identity, protocol revision and timestamp to outbound JSON. Android advertises protocol revision 4 and records the peer’s revision and app version. The receiver includes a timestamp window and a bounded duplicate cache, with compatibility state for peers that have advertised timestamp support.
- The Mac can signal that it is sleeping. Android then stops pings, Wi-Fi retries and sends for that link, clears its current Wi-Fi connection state and updates the widget. A later message can clear the asleep flag.
- Application actions negotiate higher-bandwidth work separately. File offer, answer, completion and cancellation belong to the control plane. The bytes move via the transfer service’s stream. Camera control similarly remains distinct from the H.264 stream.

[BLE receive callback](../../.reference/android-decompiled/sources/t6/f5.java#L41) · [Outgoing metadata](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L1194) · [Android sleep handler](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L5974) · [Android receive history](../../.reference/android-decompiled/sources/com/app/pingdrop/PingDropListener.java#L6654)

## File service trace below the decompiler’s Java output

The normal JADX pass left the two large file stream methods as stubs. The disassembly retains their actual DEX instructions. The receive path opens the socket input, wraps it in a buffered data stream, reads binary lengths and consumes complete chunks. It handles empty content alongside the general write path. The send path gets content through Android’s resolver and emits length-prefixed blocks. The service’s separately recovered crypto helpers confirm AES-GCM protection for file chunks. Android output helpers commit a successful MediaStore item or remove an incomplete entry. This complements the higher-level offer path and the Mac’s separate cleanup diagnostics.

[Android file-service DEX](../../.reference/android-fallback/com.app.pingdrop.FileTransferService.smali#L1022) · [Framed writes](../../.reference/android-fallback/com.app.pingdrop.FileTransferService.smali#L7780) · [Android output cleanup](../../.reference/android-decompiled/sources/t6/r4.java)

## Mac extension boundaries

- **Finder share.** The extension is an AppKit share controller. Its binary references extension context, an app-group identifier and workspace APIs. This places share intake in the extension and the primary transport in the main application. Handoff timing and large Finder selections still require a runtime run.
- **Widget.** The binary contains a timeline provider and snapshot fields for device name, battery, charging, connection, Wi-Fi and ringing. It reads shared preferences through a suite name. Its UI includes deep links into the host for file sending, opening a link and stopping a ring. It is a presentation and dispatch surface.
- **Virtual camera.** The extension has CoreMediaIO provider, device and stream source types and separately names an input stream, shared frame state, format, status and in-use state. It contains waiting and disconnected messages for when the video app has opened the camera but the phone has yet to provide frames. H.264 decoding imports are in the host application.

[Share metadata](../../.reference/mac-PingDropShare-dispatch.json) · [Widget binary strings](../../.reference/ghidra/PingDropWidget-arm64.strings.txt#L275) · [Camera extension strings](../../.reference/ghidra/com.app.PingDrop.Camera-arm64.strings.txt#L219)

## Mac native call paths

| Target | Ghidra-discovered function entries | Selected functions decompiled |
|---|---:|---:|
| Main executable | 7,535 | 88 |
| Finder share | 293 | 6 |
| Widget | 454 | 24 |
| CoreMediaIO camera | 524 | 21 |
| Total | 8,806 | 139 |

The function inventory includes compiler-generated bodies, thunks and framework-call stubs. Counts refer to arm64. The selected bodies cover known Objective-C callbacks, selected Swift targets and their first-level helpers. Widget candidates were prioritized by function size because the widget has no recovered Objective-C callbacks. Names for many internal Swift functions remain address-based.

- **BLE startup.** The main app’s peripheral-state delegate leads to native code that constructs two mutable characteristics, adds them to a primary service, registers that service and starts advertising when Bluetooth is powered on. This confirms the GATT layout independently of Android’s client code. [Peripheral state body](../../.reference/ghidra/output/main-followups/1000ba8e4.c#L65)
- **BLE receive and backpressure.** The write delegate bridges CoreBluetooth's ATT request array into Swift. Its downstream body reads the request values and uses the server’s state queue. The indication retry callback reaches a loop that attempts to send the first queued item and removes it only after CoreBluetooth accepts it. It exits when CoreBluetooth reports backpressure. [Incoming write entry](../../.reference/ghidra/output/main/1000bb1d0.c) · [Incoming write body](../../.reference/ghidra/output/main-followups/1000d8c8c.c) · [Indication drain](../../.reference/ghidra/output/main-followups/1000c3ad0.c#L110)
- **Unsubscribe and sleep.** REA opened the native unsubscribe delegate and resolved its call into the underlying Swift handler. The subscribe, unsubscribe, and macOS sleep/wake routes have separate native handlers. This agrees with the unsubscribe debounce and wake/reconnect diagnostics. [REA unsubscribe evidence](../../.reference/ghidra/rea-unsubscribe.json) · [Unsubscribe handler](../../.reference/ghidra/output/main-followups/1000d87a0.c) · [Wake handler](../../.reference/ghidra/output/main-followups/1000b4f54.c)
- **Mac notification interactions.** The native notification-response handler reads the action identifier, notification content and user info, and contains a text-response path reading the text entered by the user. This is the host-side counterpart of Android's RemoteInput reply route. [Mac response body](../../.reference/ghidra/output/main-followups/1000d9fd4.c)
- **Camera system extension.** Ghidra recovered provider client connection callbacks, device and stream property queries, the stream authorization callback, and the start and stop entries. The start entry delegates to a private Swift body. These are macOS video-app entry points, separate from the host’s Android network connection. [Camera callback inventory](../../.reference/ghidra/output/com.app.PingDrop.Camera/decompile.tsv)

The native artifacts include distinct function lists for the [main app](../../.reference/ghidra/output/main/functions.tsv), [Finder share](../../.reference/ghidra/output/PingDropShare/functions.tsv), [widget](../../.reference/ghidra/output/PingDropWidget/functions.tsv) and [camera](../../.reference/ghidra/output/com.app.PingDrop.Camera/functions.tsv). The main [decompilation index](../../.reference/ghidra/output/main-followups/decompile.tsv) identifies the exported pseudocode files by address.

## Bytecode and provenance

The Android fallback pass revisited all 17 app-area classes whose normal JADX output contained explicitly undecompiled methods. It retained smali and a second Java view. Three methods still appear as stubs in the second Java view, including both large file stream methods. The smali remains the source of evidence for those bodies. This count covers the app namespaces examined, not every third-party library method inside the APK.

The macOS native pass works on the arm64 slices of the signed release targets. Ghidra's function boundaries and pseudocode are recovered interpretations. System frameworks were available as imports without loading their full binaries into these projects, and Swift lowering can obscure names, ownership and high-level types. No Android phone was attached, so there is no runtime session proving a paired transfer, BLE fallback, calls or webcam behavior.

## Paired-device session

ADB recognized the authorized Samsung phone. PingDrop reported **Wi-Fi + Bluetooth**. Using PingDrop’s **Send to Mac** action and the system file picker, a disposable 85-byte text file reached the Mac’s Downloads folder. The received file matched the original byte for byte and by SHA-256. The temporary file copies were removed from both devices.

The phone’s Wi-Fi was turned off briefly with Bluetooth left on. PingDrop changed to **Bluetooth only** and told the user that files and camera require Wi-Fi. After Wi-Fi was enabled again, it returned to **Wi-Fi + Bluetooth** without a new QR scan or manual reconnect. This establishes the observed state transition, not exact timing or delivery of individual BLE messages. A separate Mac-to-phone test used the normal PingDrop file picker, opened through its Send Files action. After the user selected the disposable 49-byte fixture, it appeared in Android Downloads and matched the Mac original byte for byte and by SHA-256. The Downloads copies were removed from both devices. The Finder share-sheet path remains a separate test. [Handoff observations](../../.reference/live/wifi-handoff.txt)

The phone’s app was installed by Google Play and reported version 1.5.3, build 16. The extracted Play base and the APKCube base have the same signer certificate and byte-identical `classes.dex`. The complete APKs, binary manifests, and resource tables differ. The Play variant declares minimum API 32 and the APKCube variant declares 29. Both decode to the same component names and permission list. [Play manifest evidence](../../.reference/android-play/package.json) · [Play signer evidence](../../.reference/android-play/signature.json)

## PaperClip product decisions from the discussion

- PaperClip will be ad-free and is intended for public open-source release.
- PaperClip will have its own Android and macOS interface. Detailed visual and interaction choices are pending the product discussion.
- Connection behavior is an explicit improvement area. The observed transition from BLE to Wi-Fi motivates showing the current usable connection and which actions are available during a handoff.

The independent notch-surface reference is documented in [Alcove notch research](Alcove-notch-research.md).
