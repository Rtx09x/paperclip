import CoreGraphics
import SwiftUI

struct NotchCompactView: View {
    @ObservedObject var controller: NotchController
    let screenID: CGDirectDisplayID
    let compact: NotchActivity
    let expanded: Bool
    let sharesArtwork: Bool
    let width: CGFloat
    let cutout: CGFloat
    let band: CGFloat
    let restBand: CGFloat

    var body: some View {
        let gap = band > 0 ? (compact.usesLevelStrip ? cutout : max(0, cutout - 3)) : 10
        let wing: CGFloat? = if case .call = compact {
            max(0, (width - gap - 18) / 2)
        } else {
            nil
        }
        return ZStack(alignment: .bottom) {
            Rectangle().fill(.clear)
                .contentShape(Rectangle())
            if compact == .quiet {
                if band == 0 {
                    PaperClipMark.symbol("paperclip", size: 13)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.84))
                        .frame(maxHeight: .infinity)
                }
            } else if compact.usesLevelStrip {
                compactLevelStrip(width: width, cutout: gap)
                    .frame(height: restBand)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else {
                HStack(spacing: 0) {
                    compactLeading(width: width)
                        .frame(width: wing)
                        .frame(maxWidth: .infinity)
                    Color.clear.frame(width: gap)
                    compactTrailing
                        .frame(width: wing)
                        .frame(maxWidth: .infinity)
                }
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 9)
                .frame(height: restBand)
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.bottom, compactProgress == nil ? 1 : 5)
                if let progress = compactProgress {
                    NotchProgress(fraction: progress, color: compactProgressColor, height: 2)
                        .padding(.horizontal, 15)
                        .padding(.bottom, 3)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func compactLevelStrip(width: CGFloat, cutout: CGFloat) -> some View {
        let showsNumber = controller.preferences.showHUDNumbers != false
        switch compact {
        case .hud(let hud):
            NotchLevelStrip(width: width, cutout: cutout, symbol: hud.symbol, title: hud.title) {
                if let fraction = hud.fraction {
                    NotchHUDLevel(fraction: fraction, color: hudColor(hud), showsNumber: showsNumber,
                                  reducedMotion: controller.reduceMotion)
                }
            }
        case .transfer(let transfer):
            NotchTransferStrip(transfer: transfer, width: width, cutout: cutout, showsNumber: showsNumber,
                               reducedMotion: controller.reduceMotion, otherHUD: controller.hud)
        case .drop:
            NotchDropStrip(isLink: controller.dragIsLink, width: width, cutout: cutout)
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func compactLeading(width: CGFloat) -> some View {
        switch compact {
        case .quiet, .main, .timer, .transfer, .drop:
            EmptyView()
        case .call(let call):
            ViewThatFits(in: .horizontal) {
                Text(call.title).font(.system(size: 11, weight: .semibold)).fixedSize()
                NotchMarqueeText(text: call.title, animates: !controller.reduceMotion, fontSize: 11, semibold: true)
            }
            .padding(.leading, NotchDesign.compactTopCorner)
            .padding(.trailing, 3)
        case .media(let media):
            HStack(spacing: 5) {
                if !sharesArtwork {
                    NotchArtwork(data: media.artwork, playing: !media.playbackStateKnown || media.playing,
                                 size: 17, sourceBundleIdentifier: media.sourceBundleIdentifier)
                        .blur(radius: compactArtworkBlur(width: width))
                } else {
                    Color.clear.frame(width: 17, height: 17)
                }
                if controller.preferences.idleActivity == .combined, let calendar = controller.snapshot.calendar {
                    Text(calendar.selectedDay, format: .dateTime.day())
                        .monospacedDigit().foregroundStyle(notchSecondary)
                }
            }
        case .calendar(let calendar):
            Text(calendar.selectedDay, format: .dateTime.day())
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(notchMint)
        case .hud(let hud):
            if hud.usesCompactToggle {
                Image(systemName: hud.symbol)
            } else if hud.isPowerFeedback {
                HStack(spacing: 5) {
                    Text(hud.title).font(.system(size: 12, weight: .semibold))
                }
            } else {
                Label(hud.title, systemImage: hud.symbol)
            }
        }
    }

    @ViewBuilder
    private var compactTrailing: some View {
        switch compact {
        case .quiet, .main, .timer, .transfer, .drop:
            EmptyView()
        case .call(let call):
            HStack(spacing: 4) {
                Image(systemName: call.state == .ringing ? "phone.arrow.down.left.fill" : "phone.fill")
                    .font(.system(size: 10, weight: .semibold))
                if let start = call.startedAt, call.state == .active {
                    NotchCallTimer(startedAt: start)
                } else {
                    Text(call.state == .ringing ? "Ringing" : "On call")
                }
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(notchMint)
            .fixedSize()
            .padding(.trailing, NotchDesign.compactTopCorner)
            .padding(.leading, 3)
        case .media(let media):
            NotchMediaIndicator(focusSymbol: controller.compactFocusSymbol,
                                playing: media.playbackStateKnown && media.playing && !expanded,
                                reducedMotion: controller.reduceMotion, tint: controller.mediaAccent, audioLevels: controller.audioLevels)
        case .calendar(let calendar):
            Text(calendar.selectedDay, format: .dateTime.weekday(.abbreviated))
        case .hud(let hud):
            HStack(spacing: 6) {
                if hud.isPowerFeedback, let fraction = hud.fraction {
                    NotchBattery(level: Int((fraction * 100).rounded()), charging: hud.id == "charging", deviceLabel: "Mac",
                                 percentageSize: 12, showsPercentage: controller.preferences.showHUDNumbers != false, tint: hudColor(hud))
                } else if let fraction = hud.fraction {
                    NotchProgress(fraction: fraction, color: hudColor(hud), height: 4)
                        .frame(width: 47)
                }
                if (!hud.isPowerFeedback || hud.fraction == nil), let detail = hud.detail,
                   hud.fraction == nil || controller.preferences.showHUDNumbers != false {
                    if hud.isPowerFeedback { Image(systemName: hud.symbol).foregroundStyle(hudColor(hud)) }
                    if hud.usesCompactToggle {
                        Text(detail)
                            .contentTransition(.numericText(countsDown: detail == "Off"))
                            .frame(width: 24, height: 16)
                            .clipped()
                            .animation(controller.reduceMotion ? nil : .easeOut(duration: 0.16), value: detail)
                    } else {
                        Text(detail).monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(controller.reduceMotion ? nil : .easeOut(duration: 0.16), value: detail)
                        .frame(width: hud.fraction == nil ? nil : 29, alignment: .trailing)
                    }
                }
            }
        }
    }

    private func compactArtworkBlur(width: CGFloat) -> CGFloat {
        let full = controller.contourWidth(on: screenID, physicalWidth: cutout)
        let narrow = NotchDesign.trackRetractionWidth(physicalWidth: cutout, compactWidth: full)
        let fraction = (width - narrow) / max(1, full - narrow)
        return controller.retainsStripCorners ? 2.2 * (1 - min(1, max(0, fraction))) : 0
    }

    private var compactProgress: Double? {
        switch compact {
        case .call(let call):
            if let transfer = controller.activeTransfer, transfer.showsProgress { return transfer.fraction }
            return call.state == .ringing ? controller.hud?.fraction : nil
        default: return nil
        }
    }

    private var compactProgressColor: Color {
        if case .hud = compact { return .white }
        return notchMint
    }

    private func hudColor(_ hud: NotchHUD) -> Color {
        guard controller.preferences.hudColorStyle != .monochrome else { return .white.opacity(0.65) }
        switch hud.id {
        case "volume": return (hud.fraction ?? 0) >= 1 ? .init(red: 1, green: 0.22, blue: 0.38) : .init(red: 0.08, green: 0.77, blue: 0.57)
        case "charging": return .green
        case "powerConnected": return .green
        case "powerDisconnected": return .yellow
        case "battery": return .red
        case "lowPowerMode": return hud.detail == "On" ? .yellow : notchSecondary
        default: return .white.opacity(0.65)
        }
    }
}
