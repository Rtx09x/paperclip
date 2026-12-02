import AppKit
import SwiftUI

struct PrototypeExpandedView: View {
    static let contentWidth = NotchDesign.contentWidth
    @ObservedObject var prototype: NotchPrototype
    @ObservedObject var system: SystemActivities

    var body: some View {
        ZStack(alignment: .topLeading) {
            Group {
                switch prototype.page {
                case .player: player
                case .calendar: agenda
                }
            }
            .id(prototype.page)
            .transition(prototype.reducedMotion ? .identity :
                .asymmetric(insertion: .offset(y: 12).combined(with: .opacity), removal: .opacity))
        }
        .frame(width: Self.contentWidth, height: prototype.showsOutput && prototype.page == .player ? 152 : 120,
               alignment: .topLeading)
        .clipped()
        .animation(prototype.reducedMotion ? nil : .easeInOut(duration: 0.15), value: prototype.page)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private var player: some View {
        if let media = prototype.media {
            VStack(spacing: 9) {
                HStack(spacing: 12) {
                    PrototypeCover(data: media.artwork, playing: media.playing, size: 36,
                                   reducedMotion: prototype.reducedMotion, width: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(media.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                            .truncationMode(.tail)
                        Text(media.artist.isEmpty ? media.source : media.artist)
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(NotchPalette.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 7)
                    if let hud = system.hud {
                        Label(hud.detail ?? hud.title, systemImage: hud.icon)
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    } else {
                        NotchPlaybackBars(playing: media.playing, reducedMotion: prototype.reducedMotion,
                                              tint: prototype.playbackAccent)
                    }
                }
                .frame(height: 43)
                if let duration = media.duration, duration > 0 {
                    PrototypeSeekBar(media: media, duration: duration) { prototype.performMedia("seek", position: $0) }
                }
                HStack(spacing: 24) {
                    transport("previous", label: "Previous Track", icon: "backward.fill")
                    let action = media.playing ? "pause" : "play"
                    transport(action, label: media.playing ? "Pause" : "Play",
                              icon: media.playing ? "pause.fill" : "play.fill", main: true)
                    transport("next", label: "Next Track", icon: "forward.fill")
                }
                .frame(maxWidth: .infinity)
                .overlay(alignment: .trailing) {
                    Button { prototype.toggleOutput() } label: {
                        Image(systemName: "speaker.wave.2")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(prototype.showsOutput ? .white : NotchPalette.secondary)
                            .frame(width: 39, height: 37)
                            .background(prototype.showsOutput ? NotchPalette.selected : .clear,
                                        in: RoundedRectangle(cornerRadius: 12))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(prototype.showsOutput ? "Hide audio output" : "Show audio output")
                    .help(prototype.outputName)
                }
                if prototype.showsOutput {
                    outputRow
                        .transition(.opacity)
                }
            }
        } else {
            VStack(spacing: 9) {
                Image(systemName: "music.note")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(NotchPalette.secondary)
                    .accessibilityHidden(true)
                Text("Nothing playing")
                    .font(.system(size: 14, weight: .medium))
                if system.musicAccess == .permissionRequired || system.musicAccess == .denied {
                    Button("Allow Music Access") { Task { await prototype.requestMusicAccess() } }
                }
            }
            .frame(width: Self.contentWidth, height: 120)
        }
    }

    private var outputRow: some View {
        HStack(spacing: 11) {
            if let level = prototype.outputVolume {
                Image(systemName: "speaker.fill")
                    .accessibilityHidden(true)
                NotchScrubTrack(fraction: level, label: "Volume for \(prototype.outputName)",
                                    value: level.formatted(.percent.precision(.fractionLength(0))),
                                    enabled: true, continuous: true, emphasizesDrag: true, onSet: prototype.setOutputVolume)
                Image(systemName: "speaker.wave.3.fill")
                    .accessibilityHidden(true)
            } else {
                Label("\(prototype.outputName) · Fixed volume", systemImage: "speaker.fill")
                    .lineLimit(1)
            }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(NotchPalette.secondary)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(height: 23)
    }

    private func transport(_ action: String, label: String, icon: String, main: Bool = false) -> some View {
        Button { prototype.performMedia(action) } label: {
            Image(systemName: icon)
                .font(.system(size: main ? 26 : 19, weight: .medium))
                .foregroundStyle(.white.opacity(main ? 1 : 0.78))
                .frame(width: 42, height: 42)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
        .disabled(prototype.media?.actions.contains(action) != true)
    }

    private var agenda: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                Text(system.calendar.selectedDay, format: .dateTime.weekday(.abbreviated))
                    .font(.caption.weight(.semibold)).foregroundStyle(NotchPalette.calendarAccent)
                Text(system.calendar.selectedDay, format: .dateTime.day())
                    .font(.system(size: 39, weight: .medium, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())
                HStack(spacing: 7) {
                    dayButton(-1, label: "Previous day", icon: "chevron.left")
                    dayButton(1, label: "Next day", icon: "chevron.right")
                }
            }
            .frame(width: 70, alignment: .leading)

            VStack(alignment: .leading, spacing: 8) {
                Text(system.calendar.selectedDay, format: .dateTime.month(.wide).day())
                    .font(.headline)
                if system.calendar.access == .authorized {
                    if system.calendar.events.isEmpty {
                        Text("No events").font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(Array(system.calendar.events.prefix(3))) { event in
                        HStack(spacing: 7) {
                            Circle().fill(NotchPalette.eventColor(event.color)).frame(width: 4, height: 4)
                            Text(event.title).font(.caption.weight(.medium)).lineLimit(1)
                            Spacer(minLength: 3)
                            Text(event.isAllDay ? "All day" : event.startDate.formatted(date: .omitted, time: .shortened))
                                .font(.caption2.monospacedDigit()).foregroundStyle(NotchPalette.secondary)
                        }
                    }
                } else {
                    Button("Allow Calendar Access") { Task { await system.requestCalendarAccess() } }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 10)
    }

    private func dayButton(_ offset: Int, label: String, icon: String) -> some View {
        Button {
            if let date = Calendar.autoupdatingCurrent.date(byAdding: .day, value: offset, to: system.calendar.selectedDay) {
                system.selectCalendarDay(date)
            }
        } label: {
            Image(systemName: icon).font(.caption.weight(.semibold)).frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

private struct PrototypeSeekBar: View {
    let media: SystemMediaState
    let duration: Int64
    let seek: (Int64) -> Void
    @ViewState private var previewFraction: Double?
    var body: some View {
        TimelineView(.periodic(from: .now, by: media.playing ? 1 : 60)) { context in
            let current = Double(media.position(at: context.date) ?? 0) / 1000
            let total = Double(duration) / 1000
            let shown = previewFraction.map { $0 * total } ?? current
            HStack(spacing: 8) {
                Text(notchTime(shown)).frame(minWidth: 29, alignment: .leading)
                NotchScrubTrack(fraction: current / total, label: "Playback position",
                                    value: notchTime(shown), enabled: media.actions.contains("seek"),
                                    increment: min(1, 5 / total), emphasizesDrag: true, onPreview: { previewFraction = $0 }) {
                    seek(Int64(($0 * Double(duration)).rounded()))
                }
                Text("−" + notchTime(max(0, total - shown))).frame(minWidth: 34, alignment: .trailing)
            }
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .foregroundStyle(NotchPalette.secondary)
        }
    }
}

struct PrototypeMusicWing: View {
    @ObservedObject var prototype: NotchPrototype
    @ObservedObject var system: SystemActivities
    let leading: Bool

    var body: some View {
        if let media = prototype.media {
            if leading {
                PrototypeCover(data: media.artwork, playing: media.playing, size: 18,
                               reducedMotion: prototype.reducedMotion)
                    .frame(width: 24)
            } else {
                NotchPlaybackBars(playing: media.playing, reducedMotion: prototype.reducedMotion,
                                      tint: prototype.playbackAccent)
                    .frame(width: 24)
            }
        }
    }
}

private struct PrototypeCover: View {
    let data: Data?
    let playing: Bool
    let size: CGFloat
    let reducedMotion: Bool
    var width: CGFloat?

    var body: some View {
        Group {
            if let data, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [.white.opacity(0.17), .white.opacity(0.06)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.38, weight: .medium))
                        .foregroundStyle(.white.opacity(0.73))
                }
            }
        }
        .frame(width: width ?? size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.21, style: .continuous))
        .scaleEffect(playing || reducedMotion ? 1 : 0.92)
        .opacity(playing ? 1 : 0.68)
        .animation(reducedMotion ? nil : .easeOut(duration: 0.16), value: playing)
        .accessibilityHidden(true)
    }
}

struct PrototypeHUDLabel: View {
    @ObservedObject var prototype: NotchPrototype
    var body: some View {
        if let hud = prototype.displayedHUD {
            Label(hud.title, systemImage: hud.icon)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
        }
    }
}

struct PrototypeHUDLevel: View {
    @ObservedObject var prototype: NotchPrototype
    var body: some View {
        if let hud = prototype.displayedHUD {
            HStack(spacing: 6) {
                if let fraction = hud.fraction {
                    NotchLevelTrack(fraction: fraction, height: 4).frame(width: 47)
                }
                Text(hud.detail ?? "").font(.system(size: 10, weight: .medium).monospacedDigit()).lineLimit(1)
            }
        }
    }
}

private extension SystemHUD {
    var icon: String {
        switch kind {
        case .volume, .audioOutput: return "speaker.wave.2.fill"
        case .brightness: return "sun.max.fill"
        case .capsLockOn: return "capslock.fill"
        case .capsLockOff: return "capslock"
        case .screenLocked: return "lock.fill"
        case .screenUnlocked: return "lock.open.fill"
        case .focus: return symbol ?? "moon.fill"
        case .powerConnected, .powerDisconnected, .charging, .battery, .lowPowerMode:
            return symbol ?? "battery.50percent"
        }
    }
}
