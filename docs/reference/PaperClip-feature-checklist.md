> Current reconciled delivery status: [MAC-DELIVERY.md](../MAC-DELIVERY.md). This older inventory contains historical decisions; later owner decisions take precedence.

# PaperClip feature checklist

Planning reference for the Android and macOS app. The baseline is the PingDrop feature guide, Android listing, 1.5.x release notes and the inspected 1.5.3 builds. This captures capabilities for product discussion before build approval.

| Area | PingDrop capabilities to cover |
|---|---|
| Setup and trust | Guided QR pairing, fresh code when one expires, permission setup, launch on Mac login, only accept the paired peer, encrypted local communication without an account. Re-pair the same phone without clearing its history and clear the previous phone's data when replacing it. |
| Connection | Wi-Fi with Bluetooth off, BLE fallback for small actions, normal LAN and phone hotspots including local networks without internet, automatic recovery after sleep and network changes, manual reconnect, understandable Bluetooth-only reasons, a message if Android shuts down the background process, alternate ports when occupied and ordered delivery without a burst of stale notifications. |
| Notifications | Native Mac notification mirroring with app icons, per-app selection, synchronized dismissal, inline replies when supported, quiet hours, per-app delivery priority, and searchable notification history. |
| Calls | Caller identity, incoming/outgoing/missed states, answer, decline, silence and end, supported controls for volume, mute and speaker, keep the ongoing call and timer accessible when its card closes, and support for compatible app calls such as WhatsApp. PingDrop leaves audio on the phone. |
| Clipboard and links | Automatic Mac-to-Android text, explicit Android-to-Mac push from the app, tile, widget or share sheet, independent direction switches, longer text, images, history, protecting sensitive content and avoiding loops. Open shared links on either device or send text and links to the Mac clipboard. |
| Files and folders | Send both ways, send batches or entire folders, Android share sheet and picker, Mac picker, menu-bar drop, Finder and system Share integration, file offers, optional auto-accept, progress, cancellation from either side, transfer history, configurable destination, no arbitrary paywall-based size cap, and automatically send new files from a chosen folder such as Screenshots. |
| Find and proximity | Ring either device, support ringing the phone while silent where the OS allows, stop ringing, choose sounds, and optional calibrated walk-away Mac lock that accounts for active use. |
| Battery and reminders | Both devices' battery and charging state, Mac menu-bar indicator, Android notification-shade display, custom battery alerts and Mac calendar reminders on Android. |
| Media | View phone Now Playing on the Mac, play, pause and skip where the media session supports it. |
| Camera and photos | Use Android as a wireless Mac webcam, support 720p, 1080p and up to 2K where available, choose the camera, rotate video, recover a dropped stream, and request a photo that opens on the Mac. |
| Tiles, widgets and voice | Android Quick Settings tiles, small and full Android widgets, configurable Siri and Shortcuts actions for ringing, stopping, battery, files and links. |
| App experience and support | Light, dark and system themes, panel appearance preferences, accessible text sizing, onboarding tips, guides, peer-version mismatch notices, Mac updates and Android distribution updates, problem reporting and user-initiated diagnostics. |

## PaperClip decisions and additions

- Ad-free and intended for public open-source release. The capability list includes PingDrop's paid features without adopting its ads, purchase tiers, trial limits or promo-code system.
- Local networking comes first. Internet access between distant devices and Alcove-style notch integration are deferred.
- Support running entirely over local Wi-Fi with Bluetooth off. Make BLE a fallback for actions it can carry.
- Use authenticated traffic as proof of life on the route it used. Add only useful, changed connection details to messages when it makes sense. Candidate policy is one quiet probe after about 30 minutes without verified traffic on an awake, idle connection. Suppress redundant probes, respect sleep, retry on network change or user action, and measure actual idle battery cost before fixing the interval.
- Plan a native Mac dial pad and opt-in Bluetooth hands-free call audio, including switching back to the phone. Hardware verification is still needed. Notification replies are in scope. New SMS and full message history remain product decisions.

[PingDrop feature guide](https://getpingdrop.vercel.app/guide) · [Google Play listing](https://play.google.com/store/apps/details?id=com.app.pingdrop) · [Release notes](https://github.com/Neerajreddyapi/Pingdrop/blob/master/RELEASE_NOTES.md) · [Local architecture research](PingDrop-research.md)


## Confirmed PaperClip behavior

- **Sleep and shutdown.** On normal Mac sleep, quit or shutdown, try to send a short status notice over the existing connection. Delivery is best effort. Unplugging, force quit or a lost connection can prevent it. Recover on wake, network changes, manual reconnect or an action that needs the peer. Test shared Wi-Fi and phone hotspots, including local networks without internet.
- **Connection status.** Distinguish idle or last seen, explicitly sleeping or closing, checking, reachable, and unreachable on the last check. Idle time alone does not mean the other device is offline. The manual Check Connection button probes immediately. Reconnect also looks for a usable route. Use the 30-minute idle threshold as a starting point for measurement.
- **Clipboard.** Write received clipboard items to the device's regular clipboard. Do not build a PaperClip clipboard history or import OS or keyboard history. Clipboard text and images are two types of content on the same clipboard. Mac-to-phone auto-copy and phone-to-Mac explicit sending are the current working behavior. Separate switches were a PingDrop capability, and PaperClip's exact settings layout is open. Skip content explicitly marked sensitive for automatic sync. This is not a promise to recognize every secret. Opening a link on the other device is an explicit share action.
- **Sending and receiving.** Android's system share sheet should expose a clear way to send to the paired Mac. On Mac, include menu-bar drag and drop and Finder or system Share. Each receiving device gets an Ask or Auto-accept setting for the trusted paired peer, with a configurable destination. A dedicated PaperClip folder inside Downloads is the proposed default on both devices. Include progress, cancellation and transfer history. Notch drop is a future surface.
- **Sounds and convenience.** Let users choose their own sounds for Find actions and choose a distinct custom Mac ringtone for incoming calls. Include battery and charging indicators, alerts, calendar reminders, media controls, optional walk-away lock, webcam and photos, Android widgets, Siri and Shortcuts, and the app basics in the checklist. Android widget layout can be decided during design.
- **Planning gate.** Confirm the full product plan before implementing the full app. Remote internet connectivity, Alcove and additional connected-app integrations remain outside this build.

## Latest planning decisions

- Display **Mac asleep** when the phone receives an explicit sleep notice. On wake or launch, send a fresh authenticated status after reconnection. A missed notice leaves last-seen information. Do not wake a sleeping peer just to update status.
- Prioritize low idle power. Cache the last useful status, update only what changed, stop retries when sleep is known, and avoid periodic full refreshes. Treat the half-hour probe as an awake idle threshold, not a reason to wake either device. Verify idle drain on the paired hardware.
- Incoming clipboard text or images replace the current paste item. Leave native history behavior to the OS and keyboard. The Mac and Android receive settings for files are independent of clipboard settings.
- Plan Siri and Gemini adapters over the same PaperClip actions. Android Gemini integration depends on Android AppFunctions eligibility, Google preview access and distribution approval. Preserve the in-app controls regardless.
- Persistent folder behavior is open. A receive folder, a folder that sends new files once, and two-way folder mirroring have different rename, deletion and offline behavior. Do not assume automatic mirroring.
- Product decisions still open include automatic clipboard policy and sensitive-content handling, message replies versus new SMS and history, the persistent folder workflow, and the assistant actions exposed at launch. Hands-free audio switching and native clipboard history behavior need device verification.

## Idle budget, clipboard preference, and folder workflow

- **Idle memory.** Target the smallest practical footprint on both platforms. Aim for 5–20 MB idle where feasible and use 30–40 MB as the upper idle budget to test against. Measure each platform's idle working footprint with the window closed and record the metric used. Measure active file transfers, calls and camera separately.
- **Disabled features.** Stop feature-specific watchers, timers, listeners and jobs when their feature is disabled. Release related buffers and caches. Keep shared connection machinery only while an enabled capability needs it.
- **Wake behavior.** A background liveness check must not schedule an OS wake or use Wake-on-LAN just to ask whether a peer is alive. Check opportunistically while the app can run, or immediately after a user action, a wake or a network change. Avoid aggressive background scanning and retries.
- **Sensitive clipboard.** Make protection configurable. Proposed default is to skip automatic sync for explicitly marked sensitive items, while allowing a deliberate one-time send. Turning protection off permits those items through the normal configured clipboard flow. PaperClip does not keep a separate clipboard history.
- **Folders on both devices.** Choose a PaperClip folder or use the default. The proposed layout is to receive into that folder and automatically send files placed in its `Send` subfolder to the paired device. Save a copy on the receiving device. Keep the source and never mirror deletions. Wait for a file to finish copying into `Send`, remember completed sends across restarts, and honor the receiver's Ask or Auto-accept setting. Preserve a pending item if the peer is offline. The receive destination and the outbox watcher can be disabled independently.

### Confirmed idle retry rule

If the Mac explicitly reported sleep, pause background checks until it announces that it is back or the user requests a check. If the connection has been idle for about 30 minutes and the peer's state is unknown, send one authenticated probe when the local app can run. On failure, retry at spaced intervals once or twice, then stop background retries and show that the peer did not respond. New authenticated traffic, a network change, peer discovery, or an explicit user action can trigger a fresh check. Exact retry spacing is an implementation choice to tune against real handoff behavior and battery use.

### Mac menu bar and messaging decisions

- Use an actual macOS menu-bar item with a simple paperclip icon. The compact panel shows the paired device, one plain-language connection state, phone battery, and a few immediate actions. Ring and Open Link are candidates. Include compact Take Photo and Camera controls in the menu bar pop-up.
- Menu-bar drag and drop is the primary file-send gesture, with Finder Share as another entry point. Keep a dedicated Send Files button out of the small panel. Show progress and Cancel while a transfer is active.
- Keep pairing, transport details and diagnostics in Settings. Use a separate, native Mac Settings-style window. Put recent transfers and notification history behind one History entry. A clipboard entry may point to the system history, subject to OS support. PaperClip will not keep a separate clipboard archive. Exclude clipboard previews, last-transfer cards, redundant sync timestamps and large branding from the panel.
- Use compact icons for Settings and Quit, with accessible names. Use the supplied screenshots as guidance for native materials, quiet hierarchy and density while designing PaperClip's own interface.
- Messaging scope is notification replies where the originating app supports them. New SMS conversations and Mac SMS history are deferred.
- Proposed Siri and Gemini launch actions: ring and stop ringing the paired device, check its battery, check connection, send an explicitly selected file, and open an explicitly supplied link on the other device. Calls, notification reply and access to private content are not in the proposed assistant launch set. Gemini availability remains subject to the Android integration path documented above.

### Voice actions, camera, and naming

- The final product name is **PaperClip**. The owner will provide its icon. Final invocation phrasing remains open.
- Connection checks should answer whether the named paired device is reachable now. Support questions phrased in either direction, using the responding device's available connection evidence. A reachability check does not grant access to files or controls.
- Add assistant-initiated cellular calls by contact or number to the Siri plan. Resolve ambiguous contacts, confirm the destination, and place the call through the paired phone. Mac audio routing depends on a verified hands-free Bluetooth route. Test practical invocation phrases on macOS.
- Siri is the launch candidate. Gemini is optional and the proposed release plan does not depend on Google's Connected Apps developer preview, tester setup, or Play review.
- Photo is a one-shot request to take a picture on Android and bring the result to the Mac. Camera is a live Android video source exposed as a selectable Mac webcam. Keep both capabilities in the plan. Both belong in the compact Mac menu, with the photo action named Take Photo.
- The local Mac is a 13-inch M5 MacBook Air (Mac17,3). Apple's specifications do not document an NFC reader that an app can use around the notch. Future tap-to-start exploration could use an optional passive NFC tag read by the phone as a trigger for an action over the existing paired connection. It would not carry pairing secrets or media.


### Compact camera controls and tap-to-send reference

- Include **Take Photo** and **Camera** in the native menu-bar pop-up as compact icon controls alongside the other immediate actions. Use the full labels for help text, accessibility and ordinary menu presentations. Reflect camera and transfer activity only while it is relevant.
- [TapDrop](https://github.com/0x1p0/TapDrop#how-tapdrop-knows-its-the-notch) demonstrates the matching Android-to-Mac physical gesture. The Mac's ambient light sensor sees a flash from the phone screen and Wi-Fi carries the transfer. This is a reference for a future optional trigger separate from the main notch UI. Exact demo identity and compatibility with the local Mac have not been verified. Screen-context capture is a separate product choice from sending an item explicitly selected by the user.

### Build-versus-fork research and physical triggers

- Keep normal share and drag-and-drop flows available. Explore an optional Tap to Send action for an item deliberately selected on Android. The light-sensor gesture is a hardware-dependent experiment. See [TapDrop](https://github.com/0x1p0/TapDrop).
- Proposed Mac action codes are QR codes for a specific action, such as opening the phone camera or accepting a file offer. A short-lived code should refer to an action on the existing authenticated connection. It should carry no file contents or reusable credentials. Camera permission and a visible start action remain on the phone.
- No verified drop-in replacement covered the 1.5.3 feature checklist in the public documentation and release artifacts reviewed. [Bridgey](https://github.com/singeol/bridgey) and [AirBridge](https://github.com/negativepl/airbridge) are MIT-licensed native Mac and Android fork candidates with downloadable builds. Bridgey is closest to the intended lightweight scope. AirBridge covers more features and includes SMS, a photo gallery and screen sharing beyond this launch scope. Runtime benchmarks and fork suitability remain unverified.
- Other references include [Tether with KDE Connect](https://www.reddit.com/r/MacOS/comments/1x8dqry/foss_tether_a_native_macos_client_for_kde_connect/), [Myna](https://truthofmatthew.com/projects/myna/), and [AirSync](https://www.sameerasw.com/airsync). AirSync's current Mac license text includes restrictions on public distribution of modified builds. Its self-build option is distinct from the desired public-fork workflow. [Current AirSync Mac license](https://github.com/sameerasw/airsync-mac/blob/main/LICENSE)

### Superseding decisions on QR and reuse

- Drop the QR action-code idea. Keep optional physical Tap to Send as an experiment.
- Keep a notch-based interface under consideration. See [the foundation review](PaperClip-foundation-review.md) for open-source candidates and Bridgey source findings.
- Set principles, values and product intent before choosing a whole-app fork, component reuse, or a fresh implementation.

### Native implementation, media and notch direction

- Build and own the core in native Swift on macOS and Kotlin on Android. Bridgey remains a reference. DynamicNotchKit is under consideration as a UI component only. TopNotch and ILoveNotch are not UI directions for this project.
- Plan optional two-way Now Playing and supported playback controls. Put phone playback on the Mac notch surface and Mac playback in Android's native media controls where platform support allows. Show track information, duration and progress when provided, with play/pause, seek, previous/next and a clearly identified volume target where supported. Audio streaming or handoff is a separate feature decision.
- Prefer an uncluttered notch with two-finger horizontal swipes for previous/next and a downward swipe for deeper content such as calendar. Keep the surface smooth, with a visualizer only while useful, and avoid a tab-heavy layout. Provide explicit controls as well as gestures.
- Media sync is configurable. When off, stop media-specific observation and updates. When on, send changes rather than continuously streaming position. Animate progress locally from the latest playback state and stop presentation work when hidden. Explain that the feature may add battery use and measure it.
- Treat under one percentage point of additional idle battery drain over a day on each device as an aspirational target to validate against a baseline. Measure active video, transfers and media separately. Keep hardware and operating-system limitations visible in the test results.

### Superseding Mac surface decision

The initial Mac surface is the notch, with no menu-bar status item. Earlier menu-bar pop-up and drop-target choices move to the notch, while deeper controls remain in the full native window. Target replacement coverage for both PingDrop and the installed Alcove build. See [Alcove replacement checklist](Alcove-replacement-checklist.md) for the feature inventory, the motion acceptance checks, and integrations that need platform verification. The existing build-approval gate remains in effect.

### Optional menu-bar fallback

The notch remains the primary Mac surface. The menu-bar status item is hidden by default, with an optional compact shortcut to the same controls. Right-clicking the notch provides Settings, History and Quit. See the [notch interaction decisions](Alcove-replacement-checklist.md#notch-interaction-decisions) for swipe, drop and activity precedence.
