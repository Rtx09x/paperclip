# Alcove 1.7.9 and the PaperClip notch surface

## Reference build and coverage

The [native inventory](Alcove-static-inventory.md) lists the recovered main and helper class declarations and main linked libraries. The installed Alcove build is **1.7.9 (203)** with a macOS 15 minimum. REA inspected its signed-distribution bundle metadata, universal executable and embedded XPC service. The native focus is the notebook’s notch surface, how it handles input and display changes, and how those parts could inform an independent PaperClip interface. The running Alcove process was observed without changing its settings. Ghidra discovered 22,353 main arm64 function entries, including thunks and framework stubs, and recovered pseudocode for 21 selected entry points in the main pass. A separate focused pass followed the hover handler. An Objective-C analyzer warning limits automatic cross-reference coverage. [Function inventory](../../.reference/alcove/native/functions.tsv) · [Selected decompilations](../../.reference/alcove/native/decompile.tsv) [Bundle metadata](../../.reference/alcove/plist.json) · [Mach-O evidence](../../.reference/alcove/macho.json) · [Alcove website](https://tryalcove.com/)

## Architecture map

| Layer | What the build shows |
|---|---|
| Application host | A native Swift/AppKit application with SwiftUI views. The bundle declares `LSUIElement`, and the AppDelegate has launch, termination, reopen and URL entry points. Settings use a separate window. |
| Display geometry | The binary imports both `NSScreen.auxiliaryTopLeftArea` and `auxiliaryTopRightArea`, records a `safeAreaInsets` selector and imports the screen-parameters change notification. Recovered names include `ScreenManager`, `NotchController`, `NotchCoordinator` and `controllersByDisplayUUID`. The last name is evidence of per-display tracking. |
| Overlay windows | The main binary has separate `NotchPanel` and `NotchBackdropPanel` subclasses. Both return false for key-window and main-window eligibility. The interactive panel supplies mouse-enter, mouse-exit and auxiliary-button callbacks. The running app showed two same-sized, co-located windows at adjacent high window layers. |
| Input and rendering | The build contains software for swipe monitoring, hit-area behavior, dynamic contrast, blur and separate collapsed and expanded content. It imports global event-tap APIs and contains local/global monitor selectors. Their presence does not establish that each notch gesture needs global event access. |
| State and presentation | Names identify quick peeks, transient notifications, live activities, expanded content and restore tasks tracked by display. The app contains fullscreen visibility settings and imports system notifications for Space, display and sleep changes. Detailed transition priority and timing are still partly unresolved. |
| System integrations | Recovered components include media, volume, brightness and connectivity managers, lock-screen presentation, calendar and weather. The main executable links private MediaRemote and DisplayServices. The embedded `AlcoveHelper.xpc` exposes media playback, seek and queue-related methods and listens for media changes. These features are separate from the window mechanics PaperClip needs. |
| Third-party integration | The vendor site describes Alcove’s own activities and controls. No documented integration interface for a third-party PaperClip activity was found in the sources reviewed. |

[Main Objective-C metadata](../../.reference/alcove/dispatch.json) · [Frameworks and symbols](../../.reference/alcove/imports.txt) · [Notch and system component names](../../.reference/alcove/strings.txt#L5280) · [XPC helper methods](../../.reference/alcove/helper-dispatch.json)

### Observed on this Mac

The screen reported **1280 × 832 points** with a **28-point top safe-area inset**. Apple’s left/right auxiliary rectangles end at x=562 and begin at x=718, leaving a 156-point center gap. Alcove had two matching **624 × 320-point** top-centered windows. That is the software window footprint, which differs from the visible silhouette and hit area. The observation also shows why a second notch app can compete for the same region even while its visible interface looks small. The effect of two overlapping overlays on gestures was not tested. [Live window geometry](../../.reference/alcove/live-geometry.txt) · [Apple safe-area documentation](https://developer.apple.com/documentation/appkit/nsscreen/safeareainsets) · [Apple auxiliary screen area documentation](https://developer.apple.com/documentation/appkit/nsscreen/auxiliarytopleftarea-uglc?language=_1)

### Native focus and mouse handling

REA’s Objective-C selector addresses line up with the arm64 instructions. `NotchPanel.canBecomeKeyWindow` and `canBecomeMainWindow` return false, while the appearance getters return true. The mouse-enter and mouse-exit methods load the same weakly held controller and pass opposite boolean values to one handler before forwarding the event to AppKit. The shared handler updates state and can re-check pointer position when leaving. Both eligibility methods on the backdrop also return false. The combination lets the overlay render its active appearance and handle pointer interaction without making itself the front app’s main or key window. [Panel instructions](../../.reference/alcove/panels-arm64.asm#L18) · [Mouse enter](../../.reference/alcove/panel-pass/100279ad4.c) · [Mouse exit](../../.reference/alcove/panel-pass/100279ae4.c) · [Shared hover handler](../../.reference/alcove/panel-followup/100230f84.c)

### Native window setup

The recovered constructors configure both panels as transparent, shadowless and immovable. The backdrop explicitly ignores mouse events and disables mouse-move delivery. Both set a window level derived from the system shielding level. That explains the adjacent high layers observed in the session. Direct native callers also confirm that the screen geometry code reads the top safe area and both auxiliary rectangles. PaperClip can use the same public geometry APIs while choosing window levels and fullscreen behavior appropriate to its own surface. [Interactive panel setup](../../.reference/alcove/window-policy/1002798f0.c) · [Backdrop panel setup](../../.reference/alcove/window-policy/100279d88.c) · [Geometry function](../../.reference/alcove/window-policy/1000bec38.c)

## PaperClip product discussion

**Working direction from the user.** Explore a notch-first Mac surface, design original Android and Mac interfaces, improve handoff and synchronization, ship without ads, and prepare for a public open-source release. The detailed layout, interaction rules and release mechanics are still open.

One design opportunity is a compact status surface that expands for work already in progress. File negotiation, actual data transfer and reconnecting are separate states in PingDrop’s protocol. PaperClip can give those states plain labels and useful actions without asking the user to understand transport internals. A file offer can present Accept and Decline, streaming can show progress and Cancel, and a temporary Bluetooth-only connection can explain that file sending is waiting for Wi-Fi. Ringing and incoming calls can be considered separately because their urgency is different.

For an independent implementation, a small AppKit panel hosting a SwiftUI view can use public display geometry and avoid key-window focus for passive updates. PaperClip should decide how to handle an already-running notch utility, an external or unnotched display, fullscreen, and users who want the surface disabled. Those are product decisions. Alcove’s media and lock-screen machinery is outside the scope of a PaperClip notch prototype unless the product brief calls for it.

## Remaining verification

The observed build establishes geometry, separate native windows, focus policy, and component roles. It does not establish every private function or the exact behavior on all display and Space configurations. The next useful design input is what the notch should show by default, what should open on hover or click, and which events may expand it automatically. Keep the notch surface and protocol state separate so those choices can change without modifying pairing or transfer code.
