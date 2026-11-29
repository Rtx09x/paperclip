import AppKit
import SwiftUI

let notchMint = Color(red: 0.52, green: 0.91, blue: 0.77)
let notchSecondary = Color(white: 0.66)
let notchSurface = Color(white: 0.10)

struct NotchView: View {
    @ObservedObject var controller: NotchController
    let screenID: CGDirectDisplayID
    let cutout: CGFloat
    let band: CGFloat

    @ViewState private var previousExpanded: NotchActivity?

    private var expanded: Bool { controller.isExpanded(on: screenID) }
    private var activity: NotchActivity { controller.activity(on: screenID) }
    private var compact: NotchActivity { activity == .drop ? .drop : controller.compactActivity }
    private var expandedContent: NotchActivity { expanded ? activity : previousExpanded ?? activity }
    private var collapsedHeight: CGFloat { (band > 0 ? band : 28) + compact.extraCompactHeight }

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            let reveal = min(1, max(0, (height - collapsedHeight) / 35))
            let coveredLip = compact == .quiet && band > 0 ? (1 - reveal) * min(2, max(0, height - band)) : 0
            ZStack(alignment: .top) {
                Button { controller.primaryClick(on: screenID) } label: { compactBody }
                    .buttonStyle(.plain)
                    .frame(height: collapsedHeight)
                    .opacity(1 - reveal)
                    .allowsHitTesting(!expanded && reveal < 0.4 && compact != .drop)
                    .accessibilityHidden(expanded)
                    .accessibilityLabel(compact.accessibilityTitle)
                    .accessibilityHint("Open PaperClip")
                    .accessibilityAction(named: Text("Settings")) { controller.actions.settings() }
                    .accessibilityAction(named: Text("History")) { controller.actions.history() }
                if expanded || reveal > 0 {
                    expandedBody
                        .opacity(reveal)
                        .offset(y: -5 * (1 - reveal))
                        .allowsHitTesting(expanded && reveal > 0.72)
                        .accessibilityHidden(!expanded)
                }
            }
            .frame(width: geometry.size.width, height: height, alignment: .top)
            .background(.black)
            .clipShape(NotchOutline(restHeight: (band > 0 ? band : 28) + 2))
            .overlay {
                if controller.preferences.outline {
                    NotchOutline(restHeight: (band > 0 ? band : 28) + 2).strokeBorder(.white.opacity(0.22), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .mask(alignment: .top) { Rectangle().frame(height: max(0, height - coveredLip)) }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .transaction { transaction in
            if controller.reduceMotion { transaction.disablesAnimations = true }
        }
        .onChange(of: activity, initial: true) { _, current in
            if expanded { previousExpanded = current }
        }
        .onChange(of: expanded) { _, open in
            if open { previousExpanded = activity }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("PaperClip")
    }

    private var compactBody: some View {
        ZStack(alignment: .bottom) {
            Rectangle().fill(.clear)
                .contentShape(Rectangle())
            if compact == .quiet {
                if band == 0 {
                    Image(systemName: "paperclip")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.84))
                        .frame(maxHeight: .infinity)
                }
            } else {
                HStack(spacing: 0) {
                    compactLeading
                        .frame(maxWidth: .infinity, alignment: .center)
                    Color.clear.frame(width: band > 0 ? max(0, cutout - 3) : 10)
                    compactTrailing
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 9)
                .frame(maxHeight: .infinity, alignment: .center)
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
    private var compactLeading: some View {
        switch compact {
        case .quiet, .phone, .phoneActions:
            EmptyView()
        case .drop:
            Image(systemName: "arrow.down.doc.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(notchMint)
        case .call(let call):
            HStack(spacing: 6) {
                Image(systemName: call.state == .ringing ? "phone.arrow.down.left.fill" : "phone.fill")
                    .foregroundStyle(call.state == .ringing ? notchMint : .white)
                if let transfer = controller.activeTransfer {
                    Image(systemName: transfer.incoming ? "arrow.down.doc" : "arrow.up.doc")
                        .foregroundStyle(notchSecondary)
                }
                if call.state == .ringing, let hud = controller.hud {
                    Image(systemName: hud.symbol).foregroundStyle(notchSecondary)
                    if let detail = hud.detail { Text(detail).foregroundStyle(notchSecondary) }
                }
            }
        case .transfer(let transfer):
            if let hud = controller.hud {
                HStack(spacing: 5) {
                    Image(systemName: hud.symbol).foregroundStyle(.white.opacity(0.72))
                    Text(hud.detail ?? hud.title)
                }
            } else if transfer.state == .awaitingAcceptance {
                Image(systemName: "arrow.down.doc.fill").foregroundStyle(notchMint)
            } else {
                HStack(spacing: 5) {
                    Image(systemName: transfer.incoming ? "arrow.down.doc" : "arrow.up.doc").foregroundStyle(notchMint)
                    Text(transfer.fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                }
            }
        case .media(let media):
            HStack(spacing: 5) {
                NotchArtwork(data: media.artwork, playing: media.playing, size: 17)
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
            Image(systemName: hud.symbol).foregroundStyle(notchMint)
        }
    }

    @ViewBuilder
    private var compactTrailing: some View {
        switch compact {
        case .quiet, .phone, .phoneActions:
            EmptyView()
        case .drop:
            Text("Drop here").foregroundStyle(notchMint)
        case .call(let call):
            if call.state == .active, let startedAt = call.startedAt {
                HStack(spacing: 5) {
                    Text(call.title)
                    NotchCallTimer(startedAt: startedAt).fixedSize()
                        .foregroundStyle(notchSecondary)
                }
            } else {
                Text(call.title).truncationMode(.tail)
            }
        case .transfer(let transfer):
            Text(transfer.name).truncationMode(.middle)
        case .media(let media):
            Image(systemName: media.playing ? "waveform" : "pause.fill")
                .foregroundStyle(media.playing ? notchMint : notchSecondary)
                .font(.system(size: 11, weight: .semibold))
                .symbolEffect(.variableColor.cumulative.reversing, options: .repeating,
                              isActive: media.playing && !controller.reduceMotion)
        case .calendar(let calendar):
            Text(calendar.selectedDay, format: .dateTime.weekday(.abbreviated))
        case .hud(let hud):
            Text(hud.detail ?? hud.title)
        }
    }

    private var compactProgress: Double? {
        switch compact {
        case .transfer(let transfer): return transfer.fraction
        case .call(let call):
            return controller.activeTransfer?.fraction ?? (call.state == .ringing ? controller.hud?.fraction : nil)
        case .hud(let hud): return hud.fraction
        default: return nil
        }
    }

    private var compactProgressColor: Color {
        if case .hud = compact { return .white }
        return notchMint
    }

    private var expandedBody: some View {
        VStack(spacing: 0) {
            if band > 0 {
                HStack(spacing: 0) {
                    Color.clear.overlay { railLeading }
                        .frame(maxWidth: .infinity)
                    Color.clear.frame(width: cutout)
                    Color.clear.overlay { battery }
                        .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 9)
                .frame(height: band)
            }
            section
                .id(expandedContent.pageID)
                .transition(.opacity)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 17)
                .padding(.top, band > 0 ? 1 : 11)
                .padding(.bottom, 4)
            Color.clear.frame(height: 8).accessibilityHidden(true)
        }
        .frame(width: controller.expandedWidth(on: screenID), alignment: .center)
        .animation(controller.reduceMotion ? nil : .easeOut(duration: 0.14), value: expandedContent.pageID)
        .accessibilityAction(named: Text("Next page")) { controller.advance(screen: screenID) }
        .accessibilityAction(named: Text("Collapse")) { controller.collapse() }
    }

    @ViewBuilder
    private var railLeading: some View {
        if let transfer = controller.activeTransfer, case .call = expandedContent {
            Label(transfer.fraction.formatted(.percent.precision(.fractionLength(0))),
                  systemImage: transfer.incoming ? "arrow.down.doc" : "arrow.up.doc")
                .foregroundStyle(notchMint)
                .font(.system(size: 10, weight: .semibold))
        } else if let hud = controller.hud {
            Label(hud.detail ?? hud.title, systemImage: hud.symbol)
                .foregroundStyle(.secondary)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var battery: some View {
        if let level = controller.snapshot.battery {
            NotchBattery(level: level, charging: controller.snapshot.charging)
        }
    }

    @ViewBuilder
    private var section: some View {
        switch expandedContent {
        case .call(let call):
            NotchCallContent(call: call, action: controller.actions.call)
        case .transfer(let transfer):
            NotchTransferContent(transfer: transfer, perform: controller.actions.transfer)
        case .media(let media):
            NotchMediaContent(
                media: media, updated: controller.mediaUpdatedAt,
                perform: controller.actions.media, openPlayer: controller.actions.openMedia
            )
        case .calendar(let calendar):
            NotchCalendarContent(
                calendar: calendar, chooseDay: controller.actions.calendarDay,
                requestAccess: controller.actions.requestCalendarAccess,
                scrollHover: { controller.agendaHover($0, on: screenID) }
            )
        case .phoneActions:
            NotchPhoneActions(snapshot: controller.snapshot, actions: controller.actions)
        case .quiet, .phone, .hud, .drop:
            NotchPhoneSummary(snapshot: controller.snapshot, showBattery: band == 0)
        }
    }


}

private extension NotchActivity {
    var sectionTitle: String {
        switch self {
        case .call(let call): return call.state == .ringing ? "Incoming call" : "Call in progress"
        case .transfer(let transfer): return transfer.incoming ? "Receiving file" : "Sending file"
        case .media: return "Now Playing"
        case .calendar: return "Calendar"
        case .hud(let hud): return hud.title
        case .drop: return "Drop here"
        case .phoneActions: return "Phone controls"
        case .quiet, .phone: return "Phone"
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
        case .transfer(let transfer): return "\(sectionTitle), \(transfer.name), \(transfer.fraction.formatted(.percent))"
        case .media(let media): return "\(sectionTitle), \(media.title)"
        case .hud(let hud): return [hud.title, hud.detail].compactMap { $0 }.joined(separator: ", ")
        case .quiet: return "PaperClip notch"
        default: return sectionTitle
        }
    }
}

private struct NotchOutline: InsettableShape {
    var restHeight: CGFloat
    var inset: CGFloat = 0

    func path(in bounds: CGRect) -> Path {
        let rect = bounds.insetBy(dx: inset, dy: inset)
        let radius = min(29, rect.height * 0.265, rect.width * 0.18)
        let shoulder = min(11, max(0, (rect.height - restHeight) * 0.22))
        let x = rect.minX
        let y = rect.minY
        let right = rect.maxX
        let bottom = rect.maxY
        return Path { path in
            path.move(to: CGPoint(x: x, y: y))
            path.addCurve(to: CGPoint(x: x + shoulder, y: y + shoulder),
                          control1: CGPoint(x: x + shoulder * 0.80, y: y),
                          control2: CGPoint(x: x + shoulder, y: y + shoulder * 0.52))
            path.addLine(to: CGPoint(x: x + shoulder, y: bottom - radius))
            path.addQuadCurve(to: CGPoint(x: x + shoulder + radius, y: bottom),
                              control: CGPoint(x: x + shoulder, y: bottom))
            path.addLine(to: CGPoint(x: right - shoulder - radius, y: bottom))
            path.addQuadCurve(to: CGPoint(x: right - shoulder, y: bottom - radius),
                              control: CGPoint(x: right - shoulder, y: bottom))
            path.addLine(to: CGPoint(x: right - shoulder, y: y + shoulder))
            path.addCurve(to: CGPoint(x: right, y: y),
                          control1: CGPoint(x: right - shoulder, y: y + shoulder * 0.52),
                          control2: CGPoint(x: right - shoulder * 0.80, y: y))
            path.closeSubpath()
        }
    }

    func inset(by amount: CGFloat) -> Self {
        Self(restHeight: restHeight, inset: inset + amount)
    }
}
