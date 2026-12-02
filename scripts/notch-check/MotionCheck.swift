import AppKit
import SwiftUI

@main
@MainActor
struct Main {
    static func main() async {
        var preferences = NotchPreferences()
        preferences.idleActivity = .media
        let playback = NotchMedia(title: "Activity policy", source: "Fixture", playing: false)
        var snapshot = NotchSnapshot(media: playback, calendar: NotchCalendar(selectedDay: .now))
        func state(selection: NotchPanelID? = nil, hud: NotchHUD? = nil) -> NotchActivityState {
            NotchActivityState(snapshot: snapshot, preferences: preferences, playbackWasRecent: true,
                               selection: selection, hud: hud)
        }
        precondition(state().availablePanels == [.media, .main, .calendar],
                     "Main must follow the displayed activity in standalone use")
        var phonePlayback = playback
        phonePlayback.isPhone = true
        snapshot.secondaryMedia = phonePlayback
        precondition(state().activity(for: .media) == .media(playback))
        precondition(state(selection: .phoneMedia).expandedActivity == .media(phonePlayback))
        precondition(state().availablePanels == [.media, .main, .phoneMedia, .calendar])
        snapshot.secondaryMedia = nil
        snapshot.transfers = [.init(id: "file", name: "File", fraction: 0.4, state: .paused)]
        precondition(state().compactActivity == .media(playback), "Paused transfer must yield the primary slot")
        precondition(state().availablePanels.contains(.transfer("file")), "Paused transfer must remain resumable")
        let completion = NotchTransfer(id: "finished", name: "Finished file", fraction: 1, state: .completed)
        var showingCompletion = state(selection: .transfer(completion.id))
        showingCompletion.completedTransfer = completion
        precondition(showingCompletion.expandedActivity == .transfer(completion))
        precondition(showingCompletion.availablePanels.contains(.transfer(completion.id)))
        showingCompletion.completedTransfer = nil
        precondition(showingCompletion.activity(for: .transfer(completion.id)) == nil,
                     "An expired completion must release the transfer page")
        snapshot.transfers[0].state = .running
        let notice = NotchHUD(id: "volume", symbol: "speaker", title: "Volume")
        precondition(state(hud: notice).compactActivity == .transfer(snapshot.transfers[0]),
                     "A system notice must not hide active transfer progress")
        snapshot.call = .init(id: "call", state: .ringing)
        precondition(state(selection: .calendar, hud: notice).expandedActivity == .call(snapshot.call!),
                     "Incoming call must override the selected panel")
        snapshot.call?.state = .active
        precondition(state(selection: .calendar).expandedActivity == .calendar(snapshot.calendar!),
                     "An answered call must allow other panels")
        snapshot.deviceName = "Phone"
        precondition(NotchMainTile.defaults.filter { $0.appears(for: snapshot) } ==
                     [.timer, .keepAwake, .ringPhone, .takePhoto])
        precondition(NotchMainTile(rawValue: "Camera") == .legacyCamera &&
                     !NotchMainTile.legacyCamera.appears(for: snapshot))
        precondition(state().availablePanels.prefix(2) == [.call, .main],
                     "Pairing a phone must not change the activity-first page order")
        snapshot.media?.playing = true
        preferences.activityPriority = [.media, .call, .transfer]
        precondition(state().compactActivity == .media(snapshot.media!) &&
                     state().expandedActivity == .media(snapshot.media!),
                     "Playing music can take priority over an active call")
        precondition(state().availablePanels == [.media, .main, .call, .transfer("file"), .calendar])
        precondition(state(selection: .timer).expandedActivity == .timer)
        snapshot.call?.state = .ringing
        precondition(state(selection: .main).expandedActivity == .call(snapshot.call!) &&
                     state().compactActivity == .call(snapshot.call!),
                     "Ringing must override both activity priorities and manual selection")
        snapshot = NotchSnapshot()
        precondition(state().availablePanels == [.main] && state().expandedActivity == .main)

        let start = CGRect(x: 562, y: 804, width: 156, height: 28)
        let settled = CGRect(x: 445, y: 660, width: 390, height: 172)
        let motion = NotchFrameAnimation(start: start, end: settled, startedAt: 0,
                                         duration: NotchDesign.openDuration / NotchDesign.speed, opening: true)
        let frames = (0...60).map { motion.sample(elapsed: motion.duration * Double($0) / 60) }
        precondition(frames.allSatisfy { abs($0.midX - start.midX) < 0.01 && abs($0.maxY - start.maxY) < 0.01 })
        precondition(frames.contains { $0.width > settled.width && $0.height > settled.height })
        precondition(frames.dropLast().allSatisfy { motion.envelope.contains($0) })
        precondition(frames.last == settled)
        let close = NotchFrameAnimation(start: settled, end: start, startedAt: 0,
                                        duration: NotchDesign.closeDuration / NotchDesign.speed, opening: false)
        let closing = (0...60).map { close.sample(elapsed: close.duration * Double($0) / 60) }
        precondition(zip(closing, closing.dropFirst()).allSatisfy { $0.height + 0.01 >= $1.height })
        let closeSteps = zip(closing, closing.dropFirst()).map { $0.height - $1.height }
        precondition(zip(closeSteps, closeSteps.dropFirst()).allSatisfy { $0 + 0.0001 >= $1 })
        let musicStrip = CGRect(x: 518, y: 804, width: 244, height: 28)
        let compactHeight = 28 + NotchDesign.compactBottomExtension
        let bare = CGRect(x: start.minX, y: 832 - compactHeight, width: start.width, height: compactHeight)
        let compact = CGRect(x: musicStrip.minX, y: bare.minY, width: musicStrip.width, height: compactHeight)
        for (from, to) in [(bare, compact), (compact, bare)] {
            let stripMotion = NotchFrameAnimation(start: from, end: to, startedAt: 0,
                duration: NotchDesign.stripTransitionDuration / NotchDesign.speed,
                opening: false, reversible: true)
            for step in 0...120 {
                let frame = stripMotion.sample(elapsed: stripMotion.duration * Double(step) / 120)
                precondition(frame.height == compactHeight && frame.minY == bare.minY && frame.maxY == bare.maxY,
                             "Compact morph must not dip vertically")
            }
        }
        let retract = NotchFrameAnimation(start: musicStrip, end: start, startedAt: 0,
                                         duration: NotchDesign.stripTransitionDuration / NotchDesign.speed, opening: false)
        let retreat = (0...60).map { retract.sample(elapsed: retract.duration * Double($0) / 60) }
        precondition(zip(retreat, retreat.dropFirst()).allSatisfy { $0.width >= $1.width })
        precondition(retreat[30].width > start.width && retreat.last == start)
        let morph = NotchFrameAnimation(start: musicStrip, end: start, startedAt: 0,
                                        duration: retract.duration, opening: false, reversible: true)
        let reopen = NotchFrameAnimation(start: start, end: musicStrip, startedAt: 0,
                                         duration: retract.duration, opening: false, reversible: true)
        for step in 0...60 {
            let time = retract.duration * Double(step) / 60
            precondition(abs(morph.sample(elapsed: time).width - reopen.sample(elapsed: retract.duration - time).width) < 0.001)
        }
        for physical in [CGFloat(140), 156, 180] {
            for extra in [CGFloat(64), 88, 104] {
                for corners in [(CGFloat(10), CGFloat(14)), (16, 22)] {
                    let bare = NotchDesign.contourCorners(width: physical, physicalWidth: physical,
                        compactWidth: physical + extra, shoulder: corners.0, corner: corners.1)
                    let mid = NotchDesign.contourCorners(width: physical + extra / 2, physicalWidth: physical,
                        compactWidth: physical + extra, shoulder: corners.0, corner: corners.1)
                    let full = NotchDesign.contourCorners(width: physical + extra, physicalWidth: physical,
                        compactWidth: physical + extra, shoulder: corners.0, corner: corners.1)
                    precondition(bare.top == NotchDesign.physicalTopCorner && bare.bottom == NotchDesign.physicalBottomCorner)
                    precondition(full.top == corners.0 && full.bottom == corners.1)
                    precondition(mid.top == (bare.top + full.top) / 2 && mid.bottom == (bare.bottom + full.bottom) / 2)
                }
            }
        }
        let strip = CGRect(x: settled.minX, y: 804, width: settled.width, height: 28)
        let unroll = NotchFrameAnimation(start: strip, end: settled, startedAt: 0,
                                          duration: motion.duration, opening: true)
        precondition((0...60).allSatisfy { unroll.sample(elapsed: unroll.duration * Double($0) / 60).width == settled.width })

        var ruler = NotchScrollGesture()
        func rulerScroll(x: CGFloat, y: CGFloat, _ phase: NSEvent.Phase) -> NotchScrollGesture.Result {
            ruler.handle(x: x, y: y, phase: phase, momentum: [], natural: true,
                         scrollsContent: false, overRuler: true, deferDownward: true)
        }
        precondition(rulerScroll(x: 0, y: 0, .began) == .consume)
        precondition(rulerScroll(x: 6, y: 1, .changed) == .passThrough)
        precondition(rulerScroll(x: 0, y: 0, .ended) == .passThrough)
        precondition(rulerScroll(x: 0, y: 0, .began) == .consume)
        precondition(rulerScroll(x: 1, y: 36, .changed) == .consume)
        precondition(rulerScroll(x: 0, y: 0, .ended) == .down)
        var gesture = NotchScrollGesture()
        func scroll(_ y: CGFloat, _ phase: NSEvent.Phase) -> NotchScrollGesture.Result {
            gesture.handle(x: 0, y: y, phase: phase, momentum: [], natural: true,
                           scrollsContent: false, deferDownward: true)
        }
        precondition(scroll(0, .began) == .consume)
        precondition(scroll(40, .changed) == .consume && gesture.downwardPull == 40)
        precondition(scroll(0, .ended) == .down && gesture.downwardPull == 0)
        _ = scroll(0, .began)
        _ = scroll(50, .changed)
        precondition(scroll(0, .cancelled) == .consume)
        _ = scroll(0, .began)
        precondition(scroll(-40, .changed) == .up)

        let activities = NotchTransients()
        let volume = NotchHUD(id: "volume", symbol: "speaker", title: "Volume", detail: "10")
        let update = NotchHUD(id: "volume", symbol: "speaker", title: "Volume", detail: "20")
        let display = NotchHUD(id: "brightness", symbol: "sun.max", title: "Brightness")
        let first = NotchMedia(title: "First", artist: "", source: "Test", playing: true, actions: [])
        let next = NotchMedia(title: "Next", artist: "", source: "Test", playing: true, actions: [])
        let latest = NotchMedia(title: "Latest", artist: "", source: "Test", playing: true, actions: [])
        let swap = NotchStripTransition()
        for (on, off) in [("capsLockOn", "capsLockOff"), ("focus", "focus"), ("charging", "powerDisconnected")] {
            let before = NotchHUD(id: on, symbol: "", title: "", detail: "On")
            let after = NotchHUD(id: off, symbol: "", title: "", detail: "Off")
            swap.reset(to: .init(activity: .hud(before)))
            swap.update(.init(activity: .hud(after)), animated: true)
            precondition(!swap.switching && swap.presented?.activity == .hud(after))
        }
        swap.reset()
        let leg = NotchDesign.stripTransitionDuration / NotchDesign.speed + 0.06
        swap.update(.init(activity: .hud(volume)), animated: true)
        swap.update(.init(activity: .hud(update)), animated: true)
        precondition(!swap.switching && swap.presented?.activity == .hud(update))
        swap.update(.init(activity: .hud(display)), animated: true)
        precondition(swap.retracting && swap.presented?.activity == .hud(update))
        // New requests coalesce while closed; they do not flash the stale destination.
        swap.update(.init(activity: .media(first)), animated: true)
        try? await Task.sleep(for: .seconds(leg))
        precondition(!swap.retracting && swap.presented?.activity == .media(first))
        try? await Task.sleep(for: .seconds(leg))
        swap.update(.init(activity: .media(next)), animated: true)
        swap.update(.init(activity: .media(latest)), animated: true)
        precondition(swap.retracting && swap.presented?.activity == .media(first))
        try? await Task.sleep(for: .seconds(leg))
        precondition(swap.presented?.activity == .media(latest))
        try? await Task.sleep(for: .seconds(leg))
        swap.update(.init(activity: .media(latest), focusSymbol: "moon.fill"), animated: true)
        precondition(swap.retracting && swap.presented?.focusSymbol == nil)
        swap.reset(to: .init(activity: .quiet))
        try? await Task.sleep(for: .seconds(leg))
        precondition(!swap.switching && swap.presented?.activity == .quiet)
        swap.update(.init(activity: .media(first)), animated: true)
        precondition(!swap.switching && swap.presented?.activity == .media(first))
        activities.post(volume, for: 0.03)
        try? await Task.sleep(for: .milliseconds(70))
        precondition(activities.hud == nil)
        activities.post(volume, for: 1)
        activities.clearHUD()
        precondition(activities.hud == nil)
        for physical in [CGFloat(140), 156, 180] {
            let narrow = NotchDesign.trackRetractionWidth(physicalWidth: physical, compactWidth: physical + 88)
            precondition(narrow > physical && narrow < physical + 88)
            let retained = NotchDesign.contourCorners(width: narrow, physicalWidth: 0,
                compactWidth: physical + 88, shoulder: 10, corner: 14)
            precondition(retained.top == 10 && retained.bottom == 14)
        }
        precondition(NotchDesign.artworkTransitionBlur(progress: 0) == 0)
        precondition(NotchDesign.artworkTransitionBlur(progress: 1) == 0)
        precondition(NotchDesign.artworkTransitionBlur(progress: 0.5) > 0)
        print("Activity priorities, motion, gestures, unified strip replacement, coalescing and cancellation passed")
    }
}
