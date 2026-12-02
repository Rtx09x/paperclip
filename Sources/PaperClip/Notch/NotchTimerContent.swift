import SwiftUI

@MainActor
struct NotchTimerContent: View {
    @ObservedObject var timer: NotchTimer
    var scrollHover: (Bool) -> Void = { _ in }
    var tickFeedback: () -> Void = {}

    var body: some View {
        NotchTimerTimeline(timer: timer) { seconds in
            VStack(spacing: 7) {
                HStack(spacing: 14) {
                    if timer.phase == .ready { adjustment(-1) }
                    Text(notchTime(Double(seconds)))
                        .font(.system(size: 34, weight: .light, design: .rounded).monospacedDigit())
                        .foregroundStyle(timer.phase == .finished ? notchMint : .white)
                        .accessibilityLabel(timer.phase == .ready ? "Selected duration" : "Time remaining")
                        .accessibilityValue(Text(durationDescription(seconds)))
                        .frame(minWidth: 96)
                    if timer.phase == .ready { adjustment(1) }
                }
                .frame(height: 37)

                if timer.phase == .ready {
                    NotchTimerRuler(timer: timer, scrollHover: scrollHover, tickFeedback: tickFeedback)
                } else {
                    progress(seconds: seconds)
                }

                controls
            }
            .frame(maxWidth: NotchDesign.contentWidth)
        }
    }

    private func adjustment(_ step: Int) -> some View {
        Button { timer.setMinutes(timer.minutes + step) } label: {
            Image(systemName: step < 0 ? "minus" : "plus")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 26, height: 26)
        }
        .buttonStyle(NotchButtonStyle(tint: notchSecondary))
        .disabled(!NotchTimer.durationRange.contains(timer.minutes + step))
        .accessibilityLabel(step < 0 ? "Subtract one minute" : "Add one minute")
        .help(step < 0 ? "Subtract one minute" : "Add one minute")
    }

    private func progress(seconds: Int) -> some View {
        VStack(spacing: 6) {
            if timer.phase == .finished {
                Label("Timer complete", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(notchMint)
            } else {
                if timer.phase == .paused { Text("Paused").foregroundStyle(notchSecondary) }
                NotchProgress(fraction: Double(seconds) / Double(timer.minutes * 60),
                              color: timer.phase == .paused ? notchSecondary : notchMint, height: 3)
                    .accessibilityHidden(true)
            }
        }
        .font(.system(size: 11, weight: .medium))
        .frame(maxWidth: 158)
        .frame(height: 35)
    }

    private var controls: some View {
        HStack(spacing: 7) {
            switch timer.phase {
            case .ready:
                NotchTextButton("Start", symbol: "play.fill", prominent: true, action: timer.start)
            case .running:
                NotchTextButton("Pause", symbol: "pause.fill", prominent: true, action: timer.pause)
                cancelButton
            case .paused:
                NotchTextButton("Resume", symbol: "play.fill", prominent: true, action: timer.resume)
                cancelButton
            case .finished:
                NotchTextButton("Done", symbol: "checkmark", prominent: true, action: timer.cancel)
            }
        }
    }

    private var cancelButton: some View {
        NotchTextButton("Cancel", symbol: "xmark", action: timer.cancel)
    }
}

@MainActor
struct NotchTimerReadout: View {
    @ObservedObject var timer: NotchTimer

    var body: some View {
        NotchTimerTimeline(timer: timer) { seconds in
            if timer.phase == .finished {
                Text("Done")
                    .accessibilityLabel("Timer complete")
            } else {
                Text(notchTime(Double(seconds)))
                    .monospacedDigit()
                    .accessibilityLabel(timer.phase == .paused ? "Timer paused" : "Time remaining")
                    .accessibilityValue(Text(durationDescription(seconds)))
            }
        }
    }
}

@MainActor
private struct NotchTimerTimeline<Content: View>: View {
    @ObservedObject var timer: NotchTimer
    @ViewBuilder var content: (Int) -> Content

    var body: some View {
        if timer.phase == .running {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                content(timer.remainingSeconds)
            }
        } else {
            content(timer.remainingSeconds)
        }
    }
}

private func durationDescription(_ seconds: Int) -> String {
    Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
}
