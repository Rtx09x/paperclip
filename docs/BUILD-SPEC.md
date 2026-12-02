# PaperClip build spec

## Mission

Build an independent Android and macOS companion for one owner's paired devices. Android should mostly disappear into system Share, notifications and controls. The native Mac notch should host phone actions and everyday computer activities, with a full Settings and History window when needed.

## Starting point and release boundary

The workspace has a Swift pairing mockup and functional reference inventories. Read the confirmed corrections in Alcove-replacement-checklist.md and the latest updates in PaperClip-feature-checklist.md as superseding earlier notes. The release target is the agreed combined companion and notch scope. The first internal integration milestone proves authenticated pairing, reconnection and real file delivery. Remote Internet, a physical tap, Gemini, new SMS conversations, SMS history and general plugins are deferred. Use PaperClip as the working name. Keep distribution free, ad-free and local-first.

## Architecture and experience

- SwiftUI/AppKit and Kotlin/Android. The Mac app owns its notch and panels. The Android app owns setup, system activity entry points and the connected-device service. Each platform has one connection owner and one owner per stateful capability. Features translate into a shared wire protocol. A disabled feature releases its own observation and background work.
- The Mac hosts one local listener advertised as _paperclip._tcp and remembers its last listening port so Android can reconnect directly after restart. Android dials the QR endpoint for pairing and can rediscover the remembered service with Android NSD after address changes. The QR ticket is ephemeral and carries a random shared secret. Store the established credential in macOS Keychain and encrypted with Android Keystore. Authenticate before accepting any feature payload. Maintain one peer. Wi-Fi is the primary route, including hotspot and Bluetooth off. BLE is a separate fallback for small messages and uses the same trust. Never require Internet for the local link.
- Known sleep stops liveness probes until wake or manual check. Reconnect on network changes and foreground user actions. Treat authenticated activity as evidence of life. After 30 minutes of idle and unknown state, probe once and retry at most twice without waking either device. Do not imply that an aged last-seen value proves the peer is offline. Measure baseline and additional daily drain on both devices. Targets are under 1 percentage point daily idle drain and 30–40 MB idle footprint where feasible.
- Android shares files and links from system Share and exposes setup, opt-ins and history in the full app. Mac share and notch drag-and-drop start from the same transfer owner. Choose destination per device, default to Downloads/PaperClip where available, independently allow trusted auto-accept. Use a Send subdirectory for outbox files, keep originals and never mirror deletions. Offer, accept, stream bounded chunks and verify before commit. Preserve partial progress where possible, show history and allow pause, resume and cancellation.
- Native clipboard text and image delivery uses the current paste item. Mac automatic and Android explicit sending, opt-in protection for source-marked sensitive clipboard data, no private clipboard archive. Ring/stop either device, open explicit links, show battery, expose notification replies and dismissal when supported, provide calendar reminders, proximity lock, still-photo capture, media state and control in both directions, and Android tiles.
- Ordinary notifications use the native macOS channel. Ringing calls open the notch and hold it open through pointer exit. Click elsewhere collapses while ringing. Swipe up or Mac hardware mute silences both devices where supported. Answer and decline stay explicit. An active call shows identity and elapsed time. The first release controls calls on the phone. Mac microphone and speaker routing is deferred to round two.
- Drag over the actual notch to reveal Drop here. Active progress survives transient volume, charging and brightness overlays and ringing calls. Paused items yield the main slot and remain available by swiping down. Swipe down cycles available panels, swipe up closes, horizontal trackpad swipe changes tracks on media. Make haptics conditional on reliable trackpad interaction. Keep hover, focus, accessibility and Reduce Motion usable. The optional status shortcut is off by default.
- Cover Now Playing, seek and source-specific commands, calendar and weather, system status events, appearance, displays and lock-screen capabilities listed in Alcove-replacement-checklist.md. Prefer supported OS APIs. Verify actual availability and report gaps for global media, lock screen, privacy-sensitive and hardware-specific features. Keep local transfer independent of those integrations.

## Current delivery decisions

- Live camera is required alongside Take Photo. The paired Samsung must appear as a selectable camera in Mac apps. Verify live video in a camera consumer and release the phone camera and stream when use ends.
- Defer live camera and configurable Siri and Shortcuts actions to a later build. Drop the Mac widget from the delivery scope.
- The owner confirmed simultaneous phone and Mac music works.
- Finish feature work first. The owner will specify a major refactor near the end. After that refactor, finish onboarding and permissions polish, measure daily battery life, and verify signing, installation, updates and release.

## Task tree and verification

1. Set up the native builds and local artifacts. Preserve reference files and exclude them from build inputs. Verify Swift compilation, APK build and a launched Mac bundle.
2. Implement and test interoperability for QR pairing, encrypted framing, new sessions, wrong keys and truncated inputs. Establish session ownership and radio/lifecycle recovery. Verify Android and Mac exchange authenticated messages, including with Bluetooth off, hotspot and address change.
3. Deliver bidirectional files, acceptance, bounded streaming, resume/cancel and safe names, progress and history. Exercise dropped connection, cancellation, duplicate finish and receiver collisions. Connect Mac drag-and-drop and Android Share to those same flows.
4. Implement Android setup, ongoing service, permissions and system entry points. Implement Mac notch, settings and accessible actions. Verify logged-in use, display changes, fullscreen, compact/expanded transitions and competition among ringing, music, transfers and transient events.
5. Wire OS integrations to capability owners. Verify battery, ring, clipboard, notifications, media, call control, camera, calendar and shortcuts where supported. Keep a capability matrix distinguishing measured results and pending hardware or signing.
6. Build installable artifacts and replace the preview with the integrated product. Verify on the paired Mac and Samsung, measure idle cost and record reproduction steps. Hardware tests may require the owner to connect and authorize ADB.

## Wire contract for the first integration milestone

TCP, client Android and server Mac. Client sends ASCII PCL1 followed by 32 random bytes, then server sends 32 random bytes. HKDF-SHA256 uses the shared 32-byte QR/remembered secret as IKM, concatenated client and server randoms as salt, and ASCII PaperClip/PCL1/c2s or PaperClip/PCL1/s2c as info to derive 32-byte directional AES-GCM keys. Encode records as a 4-byte big-endian unsigned length followed by ciphertext and a 16-byte tag. Plaintext is UTF-8 JSON. Nonce is four zero bytes followed by an 8-byte big-endian directional counter starting at zero. Limit records to 512 KiB including tag. Abort on invalid lengths, tag failure, overflow or unexpected handshake messages. Fresh per-session keys prevent cross-session replay. The first client message is {"type":"hello","name":"…"} and the first server message is the same shape. Persist an unexpired ticket only after authenticating the peer. A live QR is paperclip://pair?v=1&host=...&port=...&key=BASE64URL_WITHOUT_PADDING&service=... . Never log a ticket or secret. Use a new socket and fresh randoms for every reconnect.

Feature messages use top-level JSON fields. Baseline commands are ping and pong (optional id string), battery (level 0–100 integer, charging boolean), presence (state awake/sleeping/closing), ring, stopRing, link (url string), clipboard (text string or image base64 string), and error (message string). File messages use type fileOffer (id/name/size), fileAccept (id/offset), fileReject (id), fileChunk (id/offset/data base64), fileEnd (id/sha256 lowercase hex), fileComplete (id), filePause (id) and fileCancel (id). File size and offsets are non-negative integer 64-bit values that remain exactly representable in JSON. Chunk plaintext payloads are at most 128 KiB before base64. Serialize record writes. Stream bytes incrementally, yield between chunks, validate sequential offsets, reject impossible lengths, and make completion idempotent. Send fileComplete only after the verified target has been committed. A separate bulk link and BLE use of the transport can extend the framing without changing credential ownership.

Start with the two native builds, authenticated Wi-Fi link and composable feature owners. Integrate the real flows before polishing their interaction. The release is verified when the agreed user workflows have run and any platform-dependent gap is explicitly evidenced.

## Device review decisions

- Keep the physical notch as one continuous black surface. Animate the pinned top-center silhouette as one presentation and reveal the contents inside it. Keep right-click as the everyday path to Settings, History and Quit. Omit on-panel page dots and close/next buttons. Two fingers down brings up the next page and up collapses, while player gestures remain local to Now Playing.
- Give phone controls their own page and use action labels such as Send file, Ring phone, Open link and Take photo. Show battery in the right shoulder when available. The Mac owner can override the paired phone’s local display name without changing the phone’s system name.
- Keep Android top-level navigation quiet and omit the repeated product logo and title from the device screen. Use the platform palette and provide System, Light and Dark appearance choices. Keep transfers and history in their own screen.
- Default to automatically accepting files from the authenticated paired device in new configurations. Keep an explicit Ask option on each receiver. An Android system text-selection action opens an eligible HTTP or HTTPS link on the Mac. Android clipboard sending has Off, Manual and Automatic modes. In Automatic, hide the manual send action and observe the clipboard only while the Android OS allows access from the focused app. Ignore remote-origin items to prevent loops. Mac clipboard sharing applies when enabled.
- Keep radio/power changes made for tests temporary. The Samsung’s power manager recognized the USB cable as an AC power source during these tests. Restore the original screen timeout and keep-awake value after physical verification.

- Keep the resting panel aligned to the exact physical cutout and add only a 2-point pointer target below it. The notch is black. Keep the phone controls as a flat page and show the battery percentage in the expanded right shoulder. A running phone ring changes that same control to Stop ringing. The phone reports when its ring starts, stops or times out.

## Mac notch acceptance

- Open from the center of the cutout. The shell holds its top and center throughout the transition. Controls keep their proportions and position as the shell reveals them.
- Swiping down advances once, swiping up collapses and stays collapsed until the pointer leaves, and reentry during closing returns to the open state. Side swipes skip tracks on the player. Reduce Motion shows the same states without intermediate sizing.
- Play, pause, seek, and skip are usable from the notch. The main controls stay centered as player-specific actions appear. Ordinary volume and brightness updates stay quiet on the trackpad. When system-key replacement is approved and supported, each keypress shows one overlay.
- Review the feel on the physical Mac before making these behaviors and controls a shared design system. Use the approved system for subsequent feature parity.

## Mac integration

- The first launch welcomes the user into a working Mac notch. The handwritten greeting ends with a heart. Pairing is an explicit choice in onboarding or Phone settings. An unpaired Mac leaves the companion listener stopped.
- The full app uses the approved contour, proportions, scrub rails and motion primitives. Idle and Now Playing are local features. Production playback comes from a real source. A brief title strip acknowledges a newly playing item and returns to the compact music view.
- Trackpad feedback depends on current contact evidence. Hover and accepted drop have distinct pulses. System feedback, Caps Lock, lock status and Keep Awake have independent settings with work scoped to each feature.
- The source-built MediaRemoteAdapter is the primary event-driven Now Playing source. Route controls to the same selected session and advertise only source-supported capabilities. Keep media keys as a consent-based fallback and Music/Spotify adapters as optional enrichment. Interpolate elapsed time locally, bound artwork and stream records, and stop the helper on disable, sleep and shutdown. Do not fabricate missing metadata or state. Verify lock-screen coverage separately.
- Verify that a fresh unpaired Mac can open and swipe the notch without starting a phone listener. Validate that an opted-in companion uses the existing authenticated link, Android Share and Finder paths. On actual hardware check haptics and media key permissions. Verify the paired phone, BLE, call routing, and battery costs separately.

## Engineering boundaries

- The authenticated link owns route choice, trust and ordered record delivery. Every paired action starts there. Local UI and native events call the same feature owners.
- Transfers own offers, decisions and durable checkpoints. Their disk lane handles reads and writes. The connection admits one inbound file chunk at a time, and outbound work waits for the preceding write. A canceled, superseded or failed route cannot advance the transfer using stale work.
- The notch controller owns presentation priority, pointer state and gestures. SwiftUI renders that state. Media, calendar, ring and transfer owners do their work independently of whether the notch is open.
- The Android foreground service owns the connected session. Screens bind to it for actions and state. Appearance changes recreate the screen without starting a parallel session. Clipboard observation follows focus and mode.
- Prefer operating-system callbacks and scoped observation. Shutdown, sleep, disabling a feature and leaving a surface release work when its owner no longer needs it. Validate idle power and memory on a real device before claiming a budget.
- Audit the seams after changes. Verify the user action, its durable side effects, how it fails and what recovery looks like. Split a file when extraction exposes a responsibility the next reader can follow independently.
