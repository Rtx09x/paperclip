# Mac completion pass

The current consolidated scope, evidence and remaining hardware/toolchain gaps are in [MAC-DELIVERY.md](../MAC-DELIVERY.md). The chronological notes below include superseded experiments.

## Outcome

Ship PaperClip as a useful standalone Mac notch with optional Android pairing. Preserve the accepted calendar layout and notch geometry. The reference for Settings is the installed DynamicNotch settings window, captured live in this pass. Real active-player media must replace the limited per-application setup. Android hardware checks follow the Mac work.

## Decisions to preserve

- **Current decision:** no automatic song-name pop-out or downward expansion on track changes. On a track or activity change, retract to a narrow extension that retains the compact corner turns, swap at that point, then reopen with no downward expansion. This latest Alcove comparison supersedes the earlier exact-bare-notch replacement endpoint. Show title/details only when the user opens the player. This supersedes the announcement and in-place-only experiments recorded below.

- One black notch surface, the accepted top attachment and bottom contour, stable expanded footprint across pages. Opening springs in both dimensions together with the contents; closing has no overshoot. Downward pull changes pages on release; upward swipe closes.
- Calendar month and agenda share the accepted fixed footprint. Two-digit large date, per-calendar colors, clickable badges, real EventKit data, and selective date transitions stay intact.
- The Mac works before phone pairing. No placeholder song or simulated playback in the shipping app. Disabling a capability releases its observation and work.
- Settings, History and Quit belong in the notch context menu. Feature controls use native Mac materials and proper sidebar organization.
- Trackpad haptics require contact evidence. No haptics for volume or brightness updates, routine page swipes or external mouse entry.
- All compact strips use the approved reversible contour morph and shared timing, including track changes, activity arrival and dismissal. Full expanded opening and closing keep their accepted motion.
- Hover haptics fire at eligible trackpad entry, before the configured opening delay. Retain the native level-change pulse: AppKit exposes fixed patterns rather than numeric strength, so the requested 1.2× amplitude is not implemented or claimed.
- Volume follows dragging continuously in whole-percent steps, without replaying duplicate device writes. Both volume and playback bars thicken from 5 to 8 points while held, with a short non-spring transition; playback seeking commits on release. Output drawer content stays unscaled until the actual surface animation settles, rather than using a guessed timer.
- Live spectrum levels update five Core Animation layers directly, with the same 60 ms interpolation and real audio bands; they do not rebuild SwiftUI on each audio update. Invisible compact content is removed while the expanded player occupies the surface. Hover departure uses movement events and one cancellable delay, replacing the 24 ms polling loop.

## Latest efficiency verification

- A controlled eight-second, five-band rendering fixture measured the previous SwiftUI bars at 9.154 CPU seconds (109.08% of one core) and the layer-backed bars at 0.126 CPU seconds (1.49%). These are isolated renderer measurements, not whole-app savings. Native presentation-layer sampling confirmed intermediate heights and exact settling; pause removes the subscription and restores resting bars.
- Native input fixture verified six increasing volume callbacks before mouse release, without writing real device volume. Four output drawer transitions were monotonic with the exact 32-point height delta. Pointer checks verified reentry cancellation, delayed exit, and cancellation on stop. Motion/track-swap checks passed.
- Initial whole-machine samples showed ChatGPT's renderer at 87–96% of one core, PaperClip at 5–6% during interaction, and no thermal warning. A later PaperClip idle stack sample was entirely waiting in event loops. No emulator, compiler or recording test was left running. These observations do not establish a physical temperature or prove the cause of warmth.
- Final rebuilt app idle check: 0.00 measured CPU seconds over 8.01 seconds (below the process timer's centisecond resolution), 80.5 MiB resident memory. Signing verification passed; the shipping app was relaunched and all temporary test processes exited. macOS still reported no thermal or performance warning.

## Work and acceptance

Owner check on 2026-12-01 confirmed the idle appearance, full opening/closing, trackpad haptics, departure aura, fullscreen, down-pull/page changes, up-close, fixed page geometry, Calendar/events/persistent access, real playback/transport/horizontal swipes, track changes, seeking, volume drawer/continuous dragging, and context menu. Remaining discrepancies from that pass: a vertical dip during compact strip changes, headphone/output icon identity, and hardware volume/brightness keys still reaching native overlays. Idle CPU/memory is being measured separately; sleep/wake is still unverified.

Follow-up fixes from that check:

- Bare, music and calendar compact states now share the same half-point bottom extension. Removed quiet-only clipping that hid extra height until the activity changed. Native surface sampling verified a fixed bottom edge throughout bare→music, a complete track swap, and music→bare; width traveled 156–244 points without vertical displacement. Full expanded spring behavior is unchanged.
- CoreAudio output detection now recognizes both CoreAudio and IOKit headphone terminal/data-source identifiers and inspects every output stream. The connected External Headphones now resolves to headphoneJack/headphones. Output symbols are shared by the player and volume/route indicators, including AirPods, Pro and Max names on Bluetooth routes. Live wired detection and native symbol availability passed; physical AirPods switching remains unverified.
- The old Accessibility permission row was stale: its visible checkmark disagreed with actual denied preflight results. Replacing only PaperClip's row with the exact current bundle restored access after the owner authenticated. Settings now distinguishes missing permission from a failed event tap, opens the relevant pane, offers retry and refreshes access after leaving System Settings without a polling timer.
- Following the final rebuild, the certificate-pinned designated requirement was unchanged and hardware access logged active. Real HID-entry synthetic volume and brightness down/up events were consumed before a downstream session tap, updated the corresponding notch indicators, and changed actual device levels. Both levels restored exactly to their initial 43.75%. The harmless control event reached the downstream tap, establishing that the observer was functioning.
- With playback paused and the notch closed, a 20.03-second kernel usage sample measured approximately 0.00478 CPU seconds (0.0239% of one core), 20.64 MiB physical footprint / 85.70 MiB resident memory, and zero interrupt/package-idle wakeups. The initial report incorrectly treated hardware clock ticks as nanoseconds; these CPU figures include the measured 125/3 timebase conversion. The earlier POSIX process-time idle check is unaffected. No thermal/performance warning was reported. Sleep/wake still requires an owner check.
- Accessory connection/disconnection names no longer render in the expanded header rail on either music or calendar pages. The player output icon still follows the real route, and the compact route-change feedback remains available while closed.

- [x] Settings reconstruction
  - Inspect the installed reference and source for its actual layout, window material, navigation density, grouping and controls.
  - Replace the rejected composition, preserve every working preference, and use one shared row/group vocabulary across Mac and companion pages.
  - Verify active live window captures for General, Notch, Now Playing and Calendar, plus keyboard navigation and toggles.
- [x] Active Mac media
  - Use the maintained, source-built local compatibility adapter used by the references, with explicit process ownership and no changes to macOS policies, signing checks or user profiles.
  - Deliver source name/artwork/title, play state, elapsed time, supported seek and transport commands from the actual active session.
  - Verify a browser video and a desktop/local player, source change, pause, resume, end of playback, disabling and wake. Report any genuine platform restriction with evidence.
- [x] Calendar color correction
  - Use a consistent bright pink for date/month accents, muted weekends, and each event's real calendar color for its badge text, time, stripe and markers.
  - Preserve layout, date animation and expanded size; inspect a render with multiple calendars and a single-digit date.
- [ ] Mac system completeness
  - Audit actual output-route identity and Bluetooth/AirPlay/wired feedback, privacy permissions, fullscreen/display selection, Keep Awake and lock feedback.
  - Test real transitions where this Mac allows it. Keep unavailable hardware/signing capabilities explicit rather than simulating them.
- [ ] Integrated verification and delivery
  - Build and launch the integrated app; stop competing notch apps.
  - Exercise hover/reversal, page pull/release, up-close/reentry, calendar event selection, system strips and restoration, Settings actions and resource lifetimes.
  - Reconcile the feature inventory with implemented, observed, and platform-blocked coverage. Do not label unverified coverage complete.

## Verification boundaries

The connected Mac is available now. Android calls, Bluetooth peer failover, Android permissions and companion end-to-end actions need the phone later. A stable distribution signing identity and macOS-controlled access may require the owner's authentication. Neither lack of a public API nor a successful build proves that a private integration works or fails; use a direct runtime probe.

## Observed in this pass

- The packaged Swift Build executable previously stamped SDK 14.0 despite compiling with 27.2 headers. Packaging now explicitly passes the selected SDK to the linker and verifies the resulting build-version load command. Deployment remains macOS 14. The actual 27.2-linked Settings window showed current native switches, Liquid Glass toolbar controls, native sidebar selection, and the redesigned reference-based grouping. The owner confirmed the visible improvement.
- Removed duplicate toolbar glass backgrounds. Closed Settings releases its SwiftUI hierarchy. Display choices include actual connected screens, calendar selections persist, and system-feedback categories and level-bar appearance have independent controls.
- Calendar color render checked with a selected `03`, today, weekends, and multiple calendar colors. Badges now tint the title/time as well as the stripe/background. Existing geometry and selective date animation are preserved. Calendar-native notifications are opt-in and reminders stop while unused.
- The music strip's extra width is 64 points, leaving room for small artwork and waveform beside the physical notch. Expanded media aligns to the top of its existing body. Content height no longer multiplies both the width overshoot and height overshoot, eliminating excess internal stretch. Geometry timing remains the accepted baseline. Long titles have a clipped, fading marquee that runs only while the player is visible and motion is enabled.
- Real native media commands reached Brave and changed a controlled player's actual playback state. Direct framework requests correctly identify the real system player. Probes linked with confirmed SDK 26.5 and 27.2 both received MediaRemote error 3 for metadata/artwork. Direct state reads stayed paused during a verified play/pause transition. CoreAudio remained active briefly after pause, so it is unsuitable as authoritative transport state.
- The native Control Center popup exposes real title/control text while open, but closing it invalidates every retained AX element. Neither local nor distributed notifications provided a passive replacement feed. The initial restriction against using an established local helper was unnecessary for this authorized product task. The primary backend is now the pinned BSD MediaRemoteAdapter, built from source during packaging. A production-path monitor verified real Brave title, artist, artwork, play state, position, duration and seek. Seeking by one second and restoring the exact original position kept the video paused. No background UI scraping or fabricated media is shipped.
- Event-driven CoreAudio now distinguishes reported output routes and same-name device changes. Volume feedback uses the native asset and respects the OS preference. Keep Awake and quiet lock sounds are opt-in. Focus state read access was denied, and lock-screen widgets, AirPods hardware coverage, and native Shortcuts packaging remain open.
- An earlier ad-hoc build had an Accessibility entry that appeared enabled while the executable reported no access. This was superseded by the persistent certificate-pinned local signer and the stale permission entry replacement recorded above. Playback metadata and commands work independently through the bundled adapter.
- Haptic contact now has a shared, scoped built-in-trackpad observer. Apple documents that AppKit latches touches to their original view, explaining why the old hover-only host could miss a finger that started elsewhere. Native registration and release/restart worked on this Mac; sample tests covered movement, jitter, lift, stale generation and multiple contacts. The callback passes system gestures through. Physical hover, fast flick, external mouse and drop feel still need the owner's hands-on pass.

## Final integration additions

- Follow-up motion/volume pass: moved playback controls down ten points within the fixed footprint; retained header position. Only an actual compact-to-expanded state change receives the opening spring. Output-panel resize uses the regular non-bouncing transition. Closing preserves output layout until the shell closes; fade progress no longer jumps with transient announcement height. Slider writes update the player bar without posting a duplicate volume HUD, and hardware volume uses a bar rather than a top-left number.
- The running-process Calendar report was confirmed in TCC logs: at 21:12:57 on Nov 30, the same PID failed the saved Calendar code requirement and macOS prompted again. Background packaging had replaced its executable while it ran. Packaging now stops the exact destination app and uses a stable certificate-pinned local identity, without Keychain/trust changes. Permission requests are single-flight and authorization transitions logged without event contents. First approval under the new identity and persistence across a subsequent update remain a live check.
- Removed synthetic sine-wave playback bars. Optional Core Audio capture drives five live bands through a separately observed monitor, without updating the entire notch snapshot each audio frame. Tone/silence tests, 30 Hz bounds, native tap creation and ten startup-failure cleanup cycles passed. Capture is scoped to active visible playback and stops on pause, disable, lock or sleep. The owner's live visualizer preference was enabled for the requested trial.

- Optional Focus observation uses a watched store, confirmed identity changes and a silent initial baseline. Atomic replacement, mode changes, malformed data, denied access, retry and stop passed fixture checks. This Mac denied the read; no Focus-off event was fabricated. Settings exposes the prerequisite and retry. Disabled/denied observation keeps no polling timer.
- Lock Screen settings separately opt into real media information and configured weather. The passive card has no nonworking transport or authentication controls. Production code placed its own window above the login shield without changing lock state and removed it on close. Sleeping displays create no overlay window or weather demand. Awake pixels and wake recovery remain unverified because the Mac locked during this pass.
- Weather uses one shared city, cache, and refresh timer for Calendar, the lock-screen card, and the Weather settings preview. Each display has its own switch. Conditions carry Open-Meteo credit.
- Native Shortcuts discovery is gated by the installed developer tools: Command Line Tools lacks `appintentsmetadataprocessor` and `appintentsnltrainingprocessor`. A compile/link probe emitted Swift constants but no discoverable action metadata. Full Xcode is required before claiming Shortcuts integration.
- Release packaging and the notch motion/gesture/HUD regression check passed after integration. The actual player card was rendered with live Brave metadata, artwork, duration, position and the paused Play icon. The compact strip is narrowed and its header moved upward. Final physical motion, input-source haptics, and current Accessibility approval remain an unlocked-Mac pass.

- Expanded edge follow-up: disabled the WindowServer shadow that added a gray hairline even with contrast outline off. A separate mouse-transparent, owned black shadow surface follows the exact notch path and closes with it. Live capture confirmed the top and corner rim is gone while the soft aura remains. Visualizer normalization now leaves more headroom (−48 to 0 dB range with a gentle power curve) instead of saturating at −9 dB. Release signature and motion checks passed.

- Output toggle follow-up: the remaining bounce was the player contents scaling to the previous larger height while the output row was removed. Output-only resize now holds content scale at one for its bounded transition, with cancellation on collapse/stop. The accepted opening/closing timing is unchanged. Visualizer spectral differences are emphasized around the true five-band mean (1.7× contrast) with faster response; five isolated tone tests confirmed independent band selection, bounds and exact silence release.

- Compact strip retraction now has a dedicated 0.30-second base duration (about 0.316 s at the current speed), rather than the distance-shortened ~0.12 s resize. It eases inward without a spring. A horizontal retraction regression check confirms continuous monotonic width and exact settling.

- Closing continuity pass: removed the closing content fade threshold that concentrated the visual handoff near the end. Closing content and shadow now fade continuously across the full contraction, with a single decelerating geometry curve and unchanged opening spring. Regression samples confirm the closing distance per frame never increases.

- Cover continuity follow-up: replaced overlapping compact/expanded artwork with a single transition-owned cover; both layouts reserve space without rendering another image. The cover is placed in the actual shrinking viewport, interpolates position/size directly from the shell contraction, and has no separate easing. Corner interpolation uses the full 144-point body range rather than the old 125-point clamp. Direct ScreenCaptureKit transition samples showed one cover through intermediate frames; full-screen endpoint capture confirmed the compact cover settles correctly. The supplied recording excluded the notch overlay, so it did not itself verify the defect. Release build and notch regressions passed.

- Calendar handoff/performance pass: non-media pages now finish fading before the compact strip appears, preventing a music cover from overlapping Calendar. Compact content is laid out at the actual viewport width. Calendar content is equatable by its complete calendar state so geometry-only frames do not reconstruct the grid. Shadow ordering now happens only on visibility changes, not every animation frame. Audio analysis stops while Calendar or another non-media page occupies the notch. Direct calendar closing samples show the event grid fading without music artwork. The approved closing geometry/timing is unchanged.

- Track-announcement cleanup: actual expanded presentation lifetime is now owned by each NotchSurface, starting on open and ending at settled close. A taller compact strip no longer reveals full player content just because of its height, and never enables the expanded shadow. An offscreen render of the production root at the 60.5-point announcement size shows only compact artwork, waveform and title. Full open/close timing remains unchanged.

- Announcement spacing/timing refinement: the track-change reveal and retract now use a dedicated 0.32-second base duration; the name remains for 2.25 seconds. The title row is 40 points high with 32-point side padding and additional bottom breathing room. No full-panel motion or shadow behavior changed.

- Correction to the preceding interpretation: the requested slowdown concerns the compact strip’s horizontal edges, not the song-name row. Title lifetime/motion was restored. Compact width retraction now uses a 0.55-second base duration (~0.58 s), taking priority even if its announcement height is also changing. The accepted full expanded-panel close remains unchanged.

- Slower side contraction: compact horizontal retraction and the track-announcement container’s height/contour retraction now both use a 0.90-second base duration (~0.95 s at current speed). The announcement had a separate timing branch, which earlier width-only adjustments did not cover. Name hold/display behavior and full-panel opening/closing are unchanged.

- Owner clarified the slow target is the thin music strip narrowing to the bare notch, separately from the song-name pop-out. Horizontal retraction now has a 1.40-second base duration. A native production-controller/window harness measured 1.495 seconds for 244 → 156 points and verified completion. Announcement reveal/retract is independently 0.22 seconds base, with its title display behavior unchanged; full expanded opening/closing remains the accepted baseline.

- Removed the track-name announcement feature at the owner’s request: title row, height branch, trigger, expiry task and timing constants are deleted. Bounded media continuity remains to avoid a false close/reopen during transient empty Now Playing frames.

- Latest correction: restored deliberate track-change collapse/reopen while keeping the name banner deleted. The old item remains during a controlled 0.50-second retraction leg, swaps at the narrow point, then the strip returns over a second 0.50-second leg. Rapid metadata updates coalesce to the latest track; hover/open, calls, transfers, HUDs, disable and reduced motion cancel or bypass the swap. Normal opening/closing timings are unchanged.

- Track-change refinement: the dip now retracts only 10 points per side (scaled with the notch setting), rather than all the way to the physical cutout. Each leg is 8% faster (0.46-second base), retaining the same controlled two-leg swap and no title banner.

- Latest track-swap tuning supersedes the shallow-dip experiment: collapse completely to the physical notch width, then reopen. Each leg now has a 0.32-second base duration (~0.34 s), about 30% faster than the 0.46-second version. No downward expansion or song-name banner.

- Geometry-derived track morph: top/bottom radii interpolate from the current compact contour to physical-notch corner tokens (4/8 pt), with progress calculated from actual displayed width between the measured cutout and resolved compact width. Different curve points therefore travel their own distances under one phase, rather than carrying fixed corner curves sideways. Normalized widths and constraints have one surface owner shared by the view and shadow. Track legs use a reversible quintic ease with zero velocity/acceleration at both endpoints. Tests cover multiple physical widths, compact widths and corner presets, plus exact reverse-path timing.

- Owner approved the geometry-derived contour morph. Preserve that shape/path/easing as the baseline. Applied the requested 1.1× track-change speed by dividing its leg duration by 1.1; other motion stays unchanged.


## December 1 delivery integration

Calendar reminder/lead-time/travel/chime policies, lock-card styles, eight native action implementations, guarded widget packaging, truthful connection feedback, pause-preserving reconnect, explicit protected clipboard sending and requested-photo handoff are integrated. See MAC-DELIVERY.md for precise runtime boundaries: Shortcuts discovery needs full Xcode; widget registration needs Apple Team signing; webcam and reliable proximity locking still require substantive implementation and hardware.

The final release build, strict signature verification, notch policy/motion checks, authenticated Swift/Kotlin wire checks, isolated transfer/clipboard/photo cases and Android assembly/lint passed. No phone was connected or emulator started. Final idle sampling included the media helper: 0.0051% of one core over 20.9 seconds, 27.0 MiB summed footprint (105.8 MiB resident). Prior expanded-playing sampling was 4.43% before artwork caching. The five-band renderer, event-driven departure detection, bounded artwork decode and disabled-feature lifecycle gates reduce unnecessary work while preserving approved behavior. No OS thermal/performance warnings were reported; the host app's energy label is not treated as resolved by this evidence.
