# Mac delivery pass

## Current hardening pass

Mac Settings groups pairing and sharing under Phone. The paired notch home defaults to Timer, Keep Awake, Ring Phone, and Take Photo. Live camera and Siri/Shortcuts are deferred. The build 36 notes below describe an earlier installed build.

The installed Mac process last reported that hardware keys required Accessibility approval. The source now refreshes event capture after permission changes, and the default Mac update build reuses and checks the installed signing identity. Physical volume and brightness keys after an update and a real incoming WhatsApp answer still need on-device verification before release.

## Outcome

Complete the agreed Mac experience around the owner-approved notch. Phone pairing stays optional. Keep the accepted geometry, motion, calendar, media controls, haptics and gesture behavior; finish functional coverage before another subjective polish pass. Android hardware verification follows when the owner connects the phone.

This file reconciles the latest conversation with `BUILD-SPEC.md`, `Alcove-replacement-checklist.md`, `PaperClip-feature-checklist.md` and the implementation. Later decisions supersede earlier menu-bar-first plans, simulated visualizers, song-name announcements and blanket claims of hidden fullscreen behavior.

## Settled rules

- One native black notch. Full opening springs with its contents; closing does not overshoot. Compact strips morph reversibly along a fixed vertical plane. Activity replacements retract to a curve-preserving narrow extension, swap, then reopen; actual idle can return to the bare notch. No track-name pop-out.
- Hover opens; downward pull changes pages on release; upward swipe closes. Media horizontal swipes change tracks where supported. Preserve contact-qualified trackpad feedback and the departure buffer.
- One activity policy owns incoming-call priority, persistent transfer progress, transient system feedback, restoration and available pages. Paused transfers yield the main slot but remain resumable.
- Incoming calls stay expanded until action or an outside click. An outside click leaves ringing active; upward swipe or hardware Mute silences both devices where supported. Answer/Decline are explicit; ordinary notifications remain native notifications.
- A dragged file must reach the notch. Drop feedback, ongoing transfer progress and expanded controls use the same transfer owner as Finder sharing and the outbox.
- Mac works without a phone. An unpaired, non-pairing app does not run the phone listener. Disabled capabilities release their own work. No ads, paywall or private clipboard archive.
- Reuse native controls, geometry, motion and services where behavior is genuinely shared. Preserve focused ownership rather than introducing a plugin framework.
- Performance matters during real playback and normal interaction, as well as idle. Keep builds bounded and run targeted checks; do not run an emulator or capture helper unnecessarily.

The standalone timer is in scope. Duration adjustment should give discrete trackpad feedback like DynamicNotch. The first-run Hello and Welcome belong in the notch, with Start leading to permission setup. Main follows the current activity and remains useful without pairing.

## Workstreams

### Resources and shared notch behavior

- [x] Inspect actual resource consumers and thermal warning state; no leftover development emulator/build/recording job found.
- [x] Measure real music playback; validate hardware-clock CPU units against POSIX process time.
- [x] Move activity/page arbitration into a pure policy shared by all notch presentation paths; protect incoming-call, transfer and standalone rules with focused checks.
- [x] Bound default Swift build parallelism to two jobs, with an explicit override.
- [x] Measure expanded playback and ordinary gesture/page use with the actual shipping app.
- [x] Integrate and verify the new capabilities against the accepted motion and lifecycle behavior.

### Standalone Mac completeness

- [x] Existing: system-wide native Now Playing metadata/transport/seek, continuous volume, native route icons, live audio bands, Calendar/EventKit and weather, hardware volume/brightness, battery/power, Caps Lock, opt-in Focus and lock feedback, Keep Awake, display selection, native Settings, optional menu shortcut, onboarding and optional phone pairing.
- [x] Finish calendar alert policies, configurable upcoming reminders, real time-to-leave readiness and optional chime/sound without permanent polling.
- [x] Audit lock-screen/read-only presentation and lifetime. Keep real authentication distinct from decorative Face ID imagery.
- [x] Compile eight native App Intents and widget source against the installed SDK; reuse existing app owners. Packaging explicitly checks prerequisites. Runtime discovery/registration remains blocked as detailed below.
- [x] Reconcile native extension/signing/toolchain prerequisites with runtime-tested coverage.

### Companion Mac completion

- [x] Make checking/reachable/failed/sleeping/last-seen state truthful and consistent in controls.
- [x] Finish reconnect feedback and preserve intentional paused transfers across reconnection.
- [x] Finish retired-peer/history cleanup and explicit one-time clipboard sharing, including marked content through a deliberate action.
- [x] Keep photo requests safe: ordinary received files must not be mistaken for a requested capture.
- [x] Give the optional menu shortcut access to the same immediate actions without a separate dashboard.
- [x] Validate pairing, bounded wire framing, outbox, disk verification, cancellation/resume and disabled-feature cleanup with isolated trust and files.

### Integration and delivery

- [x] Build/sign/launch once independent changes are coherent; verify the stable identity and saved permissions.
- [x] Recheck activity overlap, file/call controls, capability toggles and bounded resource lifetime.
- [x] Reconcile README and inventories with what is implemented, what ran and what still needs hardware.
- [ ] Next owner session: connect the Samsung for real Android connection/permission/call/photo checks. No device or emulator is running in this pass.

## Explicit remaining verification boundaries

- Real Android calling privileges, Bluetooth fallback/hands-free behavior, photo capture and phone background operation need the Samsung.
- Physical AirPods/model battery coverage, additional displays and a real sleep/wake cycle require relevant hardware/session checks.
- Webcam remains unimplemented: it needs a real Android video producer, authenticated transport/decoder, CMIO provider and team-signed extension activation. Widget source compiles, but shared-container/gallery registration is not enabled in this local-certificate build. No Apple Team signing identity is installed.
- Reliable walk-away locking remains unimplemented: the current Bluetooth roles do not supply identity-bound, calibrated phone proximity while Wi-Fi is active. Never substitute lock-on-disconnect.
- Full Xcode App Intents metadata tooling is absent from the selected Command Line Tools. Compile/source readiness and runtime Shortcuts discovery are different verification states.
- Passive physical tap/flash transfer remains round two. New SMS/history, remote Internet, Gemini and general plugin support remain deferred.
- The owner deferred the coffee destination to the end of release preparation.

## Current performance evidence

The kernel probe originally treated hardware clock ticks as nanoseconds. An empirical comparison with `getrusage` established this Mac's 125/3 conversion; all new CPU reports use it. The earlier eight-second POSIX idle check is unaffected. With a paused track, the corrected twenty-second sample was about 0.024% of one core and 20.6 MiB footprint. With music playing in the compact strip, the first twenty-second sample was about 0.81% of one core and 27.9 MiB footprint. Resident memory includes shared pages and is reported separately from footprint.


## Delivery evidence — December 1

- Calendar reminders, upcoming-event lead time, optional sound, mapped-event Time to Leave and the hourly chime are implemented. Scheduling/coalescing, bounded catch-up, local-hour/DST behavior and genuine MapKit ETA checks passed. Actual Location Services and Notification Center delivery still need an explicit owner enable/permission pass. No real events were edited.
- Read-only lock cards offer Glass, Frosted and Clear styles. Placement/cleanup were checked; awake locked rendering and sleep/wake remain unverified. Authentication stays native; the Mac does not gain Face ID.
- A photo request has one expiring ID. Only the matching verified, bounded JPEG/PNG opens once in Preview. Ordinary image transfers never trigger that action. Mac fixtures covered wrong IDs, duplicates, cancellation, expiry and misleading file types; Android carries the ID only through explicit requested capture/share. Physical capture remains a phone test.
- Connection status, offline file queuing, local/remote pause preservation, retired-peer cleanup and explicit clipboard sending passed isolated checks. Swift/Kotlin authenticated wire and malformed/BLE-frame checks passed.
- Mac release packaging and strict signature verification passed using the same local certificate. Actual saved Calendar authorization and hardware-key access survived rebuilds. Android debug assembly and lint passed without starting an emulator.
- Shared notch activity arbitration has focused checks for ringing-call precedence, transfer restoration, paused transfers and unpaired pages. Compact media arrival, departure and track swaps keep a fixed bottom plane. Current media/calendar geometry and full opening/closing are preserved.
- Five live bands use compositor layers rather than reconstructing SwiftUI per audio frame. A single bounded 160-pixel artwork decode survives animation frames. Departure tracking is event-driven. Disabled local music/calendar/power modes now release owned observation unless another enabled consumer needs it. Default Swift builds use two jobs. Transfer history persistence is at state boundaries, not per chunk; resumable incoming offsets recover from actual partial-file length.
- The unused reference PingDrop app and no-device ADB server were stopped. No emulator, Gradle daemon, test capture or build worker was left running. The host's own audio helper was left alone.

### Resource measurements

All CPU percentages below are fractions of **one CPU core**, not total-machine utilization. Hardware ticks are converted with this Mac's measured 125/3 timebase.

| Scenario | CPU | Memory footprint | Scope |
| --- | ---: | ---: | --- |
| Paused, closed | 0.024% | 20.6 MiB | Main process, 20 s |
| Playing, compact | 0.81% | 27.9 MiB | Main process, 20 s |
| Playing, expanded | 4.43% | 28.4 MiB | Main process, 20.8 s, before final artwork caching |
| Four hover/open/close cycles | 4.35% | 20.3 MiB | Main process, 21.3 s |
| Final quiescent app + media helper | 0.0051% | 27.0 MiB summed | Two processes, 20.9 s |

The final quiescent sample is not a playback benchmark. Resident memory was 105.8 MiB summed and includes shared pages. The OS reported no thermal/performance warnings. ChatGPT had previously been the dominant CPU consumer; its later snapshot was quiet, but these observations do not prove physical temperature or eliminate the host app's energy warning. Physical Android battery drain and large real Wi-Fi transfer load remain device checks.


## Reference refinement — December 1, after owner comparison

The owner's latest Alcove comparison supersedes the earlier track-change requirement to hit the exact bare-notch width. A replacement keeps enough width for both compact corner turns (`physical width + twice the larger compact radius`, bounded by the resting strip). Actual no-activity idle still settles to the bare notch.

- One `NotchStripTransition` now owns activity replacement, coalescing and cancellation for music, different HUD types, transfer/call/calendar content and Focus changes. HUD expiry stays in its separate deadline owner; the old track-only replacement and duplicate HUD replacement paths were removed. Volume/brightness numbers, elapsed time and transfer progress update continuously within their current activity. Hover/full expansion, Reduce Motion, file drop and urgent ringing bypass the replacement queue.
- Compact system indicators use the same corner family as the music strip. Surface and shadow read the same geometry. Artwork blur follows the displayed geometric phase, with no independent animation clock; stationary artwork stays sharp.
- A persistent enabled/readable Focus symbol occupies the media indicator slot, in compact and expanded layouts. The live-band view and audio capture are removed while Focus occupies it. Permission denial remains explicit; no guessed Focus state is shown.
- Sound and Display labels match the reference. Level values are whole numbers with the same numeric transition family as calendar dates; mute is Sound at zero. Existing configurable numeric visibility remains respected.
- Calendar retains its fixed footprint, two-digit large date and selective number motion. The agenda/month widths, lighter date typography, abbreviated pink headings, white selected-day circle, compact all-day/birthday badges, location line and bounded “more events” navigation follow the supplied screenshots. Birthday styling comes from the EventKit calendar type, not a title guess.
- Focused transition checks cover same-activity value updates, cross-category replacement, rapid request coalescing, track changes, Focus identity, cancellation, expiry, retained-corner geometry and blur endpoints. Calendar synthetic rendering was inspected at 2×. Native release build/signature verification passed; owner comparison of the new feel remains the next subjective check.


### Sound/Display spacing and host energy follow-up

Sound and Display now align their leading label and trailing level to symmetric 18-point insets. The level uses a 44-point track, a five-point gap and a bounded three-digit number. The shared level control animates its fill over 0.16 seconds without a spring and adds a faint tinted shadow. NumericText receives the numeric value so increasing/decreasing values choose the corresponding roll direction. Display uses sun.max.fill. A live shipping-window capture confirmed the Sound layout. Release packaging/signature checks passed.

The owner's new warmth report corresponded to ChatGPT's renderer at 70.2% of one core and about 2.1 GB resident, while PaperClip was 0.9%. No compiler/emulator/capture helper remained. The unused REA server was stopped and the ChatGPT window hidden. Two corrected 20-second renderer samples averaged 7.0% then 3.5%, with later snapshots 0.2% then 0.1%. Physical temperature was not measured. macOS reported no thermal warning. ChatGPT was left hidden to reduce visible rendering during continued work.

## Standalone review build

On the 156-point physical cutout, the numbered Sound and Display strip now measures 340 points. The meter keeps its five-point height and gains a soft level-dependent glow. In a live hardware-key check, both levels changed and the open page’s upper-left rail had zero changed pixels in the sampled region. Rendered glow intensity increased across 25, 75 and 100 percent.

Main follows the primary activity and offers standalone and paired actions. Active call, transfer and playing media order is configurable. Ringing calls keep their override. The timer uses a continuous deadline and only schedules display ticks while its countdown is visible. Start, Pause, Resume and Cancel passed through the shipping app. A real one-minute timer completed. Physical timer detent feel still needs owner review.

Power notices distinguish external power, actual charging, loss of power, charging stopping on AC, low battery and Low Power Mode. Source and automatic power-mode changes coalesce. Physical cable transitions remain a hardware check. Caps Lock is independently configurable under System Feedback.

The first-run release replay showed handwritten Hello, Welcome and the heart on the physical notch. Start opened the permissions window. Right-click opened General settings. Settings → About → Show Welcome replays setup without clearing saved preferences. The stable-signed local app was updated in place.

A restart audit found and removed two orphaned media readers. The signed framework now watches the owning app’s process exit with a kernel event. An isolated abrupt-parent-exit test confirmed the reader disappeared. Media snapshots keep the source playback timestamp so unrelated updates do not advance the model or force a redraw. Visualizer capture and calendar visibility follow the displayed page and display-sleep notifications.

The owner confirmed a photo taken on the Samsung reaches the Mac clipboard. A local Android notification with a reply action reached PaperClip’s Mac history with the reply action recognized after restarting the phone companion. Before that restart the Samsung reported Wi-Fi connected, but the same test notification did not arrive. The reply round trip, live cellular call and physical Mac sleep/wake still need end-to-end confirmation.

On the Samsung, notification traffic now triggers a reachability probe when the Mac has been silent for at least eight seconds. In a physical-device test, the Mac app was suspended with its Wi-Fi socket still open. Android changed to Reconnecting, re-established the link when the Mac app resumed, and delivered the pending test notification with Reply available. Neither app was restarted during recovery.

## Round-one paired release candidate, December 2

Call controls belong to the phone. The Mac release supports the actions Android reports and excludes the experimental hands-free audio handler and setup UI. Live calls were deferred at the owner's request. The phone's setup and permissions page and the Mac Devices page now show pairing and recovery actions. A local update on both devices preserved existing trust.

Physical Galaxy M35 checks in this pass covered notification reply delivery to the originating test app, bidirectional clipboard text and images, byte-matched files in both directions, manual approval and cancellation. Before changing the transfer protocol, interrupting Wi-Fi after 6 MiB of a 72 MiB upload allowed the transfer to resume and finish byte-for-byte. A radio-cycle test exposed a Mac crash on service registration. Each registration now owns fresh characteristics.

New peers negotiate authenticated binary file chunks. Legacy peers retain JSON/base64. The Swift/Kotlin harness exercised both formats in both directions, byte equality, final digests, malformed record rejection, reconnection and simulated sleep/wake. Compact and expanded notch layouts cover transfer direction, progress, pending approval, pause, completion and navigation between files. The fixed-size view was rendered with long filenames.

On the Galaxy M35, two Bluetooth off/on cycles reauthenticated without restarting PaperClip. Ring Phone and Stop Ringing worked on both cycles. Returning to Wi-Fi resumed a 144 MiB transfer and the received file matched the original.

On the existing router, two 72 MiB production transfers per direction averaged 82–108 Mbps per run to the Samsung and 94–116 Mbps back, including completion. A direct TCP benchmark over the same router measured 119–125 Mbps and 144–152 Mbps respectively. Four parallel streams did not improve those rates. An encrypted Mac loopback benchmark using the Swift and Kotlin implementations exceeded 1 Gbps both ways. Loopback does not establish the phone's sustained speed. A later two-run router-only repeat, again bypassing PaperClip, measured 143–161 Mbps to the phone and 55–64 Mbps back. The 5 GHz phone hotspot measured 516–641 Mbps to the phone and 526–574 Mbps back on its direct interface, with cellular data off. Build 14 sends endpoint changes over the authenticated Bluetooth session and drops an IPv4 connection whose bound address disappears. The integration harness verified changed-address delivery, legacy peers, duplicate and invalid hints, and wrong-key rejection. Direct hotspot handoff is still experimental: in a physical 72 MiB send, Android continued to display Wi-Fi, the Mac had no established TCP connection on the hotspot, and the queued file missed a 45-second deadline. The hotspot rates above are raw network measurements. File transfer speed and battery cost on that route are unverified.

Build 11 also survived a physical Mac sleep and wake without restarting. A fresh authenticated file reached the Samsung after wake and matched the source byte-for-byte.

The local DMG and APK are for device testing. Public signing and distribution, selectable system webcam, calibrated walk-away locking and live SIM/VoIP testing remain separate work.

## Local build 36

Installed the matched DMG and APK on the Mac and Galaxy M35. In Devices → Open Camera, starting the preview produced a request on Android. After approving it, the Mac reported live decoded frames. Stopping preview disconnected the Android camera and left its active camera client list empty. This local build exposes the preview; an Apple team-signed build with the camera extension is required to select PaperClip Camera in another Mac app. The CMIO provider and sink compiled and passed an isolated source, queue and capture-demand check. Third-party camera selection still needs a signed-device test.

Lock Screen settings now support optional walk-away locking. With the Mac and Samsung connected over Wi-Fi, enabling the feature showed authenticated Bluetooth samples from the paired phone. It was switched off again before calibration. A real near/far calibration and physical lock remain owner-environment checks. A radio disconnect alone does not lock the Mac.

Phone → Siri & Shortcuts exposes a master switch and six action categories for eight native intents. Permission policy checks passed. Registration needs Apple's App Intents metadata processor, unavailable in this machine's installed Command Line Tools. Desktop widget packaging and publication were removed. Android widget and tile entry points remain. The owner confirmed simultaneous playback on the two devices.
