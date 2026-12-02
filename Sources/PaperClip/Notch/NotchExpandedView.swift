import CoreGraphics
import SwiftUI

struct NotchExpandedView: View {
    @ObservedObject var controller: NotchController
    let screenID: CGDirectDisplayID
    let expandedContent: NotchActivity
    let expanded: Bool
    let outputVisible: Bool
    let sharesArtwork: Bool
    let expandedHeight: CGFloat
    let cutout: CGFloat
    let band: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            if band > 0 {
                HStack(spacing: 0) {
                    Color.clear.overlay(alignment: expandedContent == .main ? .leading : .center) {
                        railLeading.padding(.leading, expandedContent == .main ? NotchDesign.shoulder + NotchDesign.horizontalInset : 0)
                    }
                        .frame(maxWidth: .infinity)
                    Color.clear.frame(width: cutout)
                    Color.clear.overlay(alignment: expandedContent == .main ? .trailing : .center) {
                        battery.padding(.trailing, expandedContent == .main ? NotchDesign.shoulder + NotchDesign.horizontalInset : 0)
                    }
                        .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, expandedContent == .main ? 0 : 9)
                .frame(height: band)
            }
            ZStack {
                section
                    .id(expandedContent.pageID)
                    .transition(.asymmetric(
                        insertion: .offset(y: 12).combined(with: .opacity),
                        removal: .modifier(active: NotchPageBlur(radius: 2), identity: NotchPageBlur(radius: 0))
                            .combined(with: .opacity)
                    ))
            }
                .animation(controller.reduceMotion ? nil : .easeInOut(duration: 0.16), value: expandedContent.pageID)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 17)
                .padding(.top, band > 0 ? 1 : 11)
                .padding(.bottom, 4)
            Color.clear.frame(height: 8).accessibilityHidden(true)
        }
        .frame(width: controller.expandedWidth(on: screenID), height: expandedHeight, alignment: .top)
        .clipped()
        .accessibilityAction(named: Text("Next page")) { controller.advance(screen: screenID) }
        .accessibilityAction(named: Text("Collapse")) { controller.collapse() }
    }

    @ViewBuilder
    private var railLeading: some View {
        if expandedContent == .main, controller.snapshot.hasPhone {
            NotchPhoneStatus(snapshot: controller.snapshot)
        } else if let transfer = controller.activeTransfer, transfer.showsProgress, case .call = expandedContent {
            Label(transfer.fraction.formatted(.percent.precision(.fractionLength(0))),
                  systemImage: transfer.incoming ? "arrow.down.doc" : "arrow.up.doc")
                .foregroundStyle(notchMint)
                .font(.system(size: 10, weight: .semibold))
        }
    }

    @ViewBuilder
    private var battery: some View {
        if expandedContent == .main {
            NotchMainBattery(snapshot: controller.snapshot)
        }
    }

    @ViewBuilder
    private var section: some View {
        switch expandedContent {
        case .call(let call):
            NotchCallContent(call: call, action: controller.actions.call)
                .frame(width: min(NotchDesign.contentWidth, controller.expandedWidth(on: screenID) - 72))
        case .transfer(let transfer):
            NotchTransferContent(
                transfer: transfer, transfers: controller.transferPages,
                perform: controller.actions.transfer,
                select: { controller.showPage(.transfer($0), on: screenID) },
                dismiss: { controller.dismissCompletedTransfer(transfer.id) }, reducedMotion: controller.reduceMotion
            )
            .frame(width: min(NotchDesign.contentWidth, controller.expandedWidth(on: screenID) - 72))
        case .media(let media):
            NotchMediaContent(
                media: media, updated: controller.mediaUpdatedAt,
                accent: controller.mediaAccent, animatePlayback: expanded && !controller.reduceMotion,
                showsOutput: outputVisible, toggleOutput: controller.toggleMediaOutput,
                perform: { controller.actions.media(media.isPhone, $0, $1, $2) }, openPlayer: controller.actions.openMedia,
                audioLevels: media.isPhone ? nil : controller.audioLevels, showsArtwork: !sharesArtwork,
                focusSymbol: controller.snapshot.focusSymbol
            )
            .frame(width: min(NotchDesign.contentWidth, controller.expandedWidth(on: screenID) - 72))
        case .calendar(let calendar):
            NotchCalendarContent(
                calendar: calendar, chooseDay: controller.actions.calendarDay,
                requestAccess: controller.actions.requestCalendarAccess,
                scrollHover: { controller.agendaHover($0, on: screenID) }
            )
            .equatable()
        case .main:
            NotchMainContent(
                snapshot: controller.snapshot, preferences: controller.preferences,
                actions: controller.actions, timer: controller.timer,
                openTimer: { controller.showPage(.timer, on: screenID) },
                showsInlineBattery: band <= 0
            )
            .frame(width: min(NotchDesign.contentWidth, controller.expandedWidth(on: screenID) - 72))
        case .timer:
            NotchTimerContent(timer: controller.timer,
                              scrollHover: { controller.timerRulerHover($0, on: screenID) },
                              tickFeedback: { controller.timerDetent(on: screenID) })
                .frame(width: min(NotchDesign.contentWidth, controller.expandedWidth(on: screenID) - 72))
        case .quiet, .hud, .drop:
            EmptyView()
        }
    }
}

extension NotchActivity {
    var sectionTitle: String {
        switch self {
        case .call(let call): return call.state == .ringing ? "Incoming call" : "Call in progress"
        case .transfer(let transfer): return transfer.statusTitle
        case .media: return "Now Playing"
        case .calendar: return "Calendar"
        case .hud(let hud): return hud.title
        case .drop: return "Drop here"
        case .main: return "Main"
        case .timer: return "Timer"
        case .quiet: return "PaperClip"
        }
    }

    var pageID: String {
        switch self {
        case .call(let call): return "call.\(call.id)"
        case .transfer(let transfer): return "transfer.\(transfer.id)"
        default: return sectionTitle
        }
    }

    var accessibilityTitle: String {
        switch self {
        case .call(let call): return "\(sectionTitle), \(call.title)"
        case .transfer(let transfer):
            let title = "\(sectionTitle), \(transfer.name)"
            return transfer.showsProgress ? "\(title), \(transfer.fraction.formatted(.percent))" : title
        case .media(let media): return "\(sectionTitle), \(media.title.isEmpty ? media.source : media.title)"
        case .hud(let hud): return [hud.title, hud.detail].compactMap { $0 }.joined(separator: ", ")
        case .quiet: return "PaperClip notch"
        default: return sectionTitle
        }
    }
}

private struct NotchPageBlur: ViewModifier {
    let radius: CGFloat

    func body(content: Content) -> some View {
        content.blur(radius: radius)
    }
}
