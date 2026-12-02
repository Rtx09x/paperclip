import AppKit
import SwiftUI

let notchMint = Color(red: 0.52, green: 0.91, blue: 0.77)
let notchSecondary = Color(white: 0.66)
let notchSurface = Color(white: 0.10)

@MainActor
final class NotchPresentation: ObservableObject {
    @Published var expandedContentVisible = false
    @Published var resizingMediaOutput = false
}

struct NotchView: View {
    @ObservedObject var controller: NotchController
    @ObservedObject var presentation: NotchPresentation
    let screenID: CGDirectDisplayID
    let cutout: CGFloat
    let band: CGFloat

    @ViewState private var previousExpanded: NotchActivity?
    @ViewState private var previousOutput = false

    private var expanded: Bool { controller.isExpanded(on: screenID) }
    private var showingWelcome: Bool { controller.welcomeScreen == screenID }
    private var activity: NotchActivity { controller.activity(on: screenID) }
    private var compact: NotchActivity { activity == .drop ? .drop : controller.compactActivity }
    private var expandedContent: NotchActivity { expanded ? activity : previousExpanded ?? activity }
    private var restBand: CGFloat { band > 0 ? band : 28 }
    private var collapsedHeight: CGFloat {
        restBand + compact.extraCompactHeight
    }
    private var outputVisible: Bool { expanded ? controller.showsMediaOutput : previousOutput }
    private var presentingMedia: Bool {
        if case .media = expandedContent { return true }
        return false
    }
    private var sharedMediaArtwork: NotchMedia? {
        guard expanded || presentation.expandedContentVisible,
              case .media(let expandedMedia) = expandedContent, case .media(let media) = compact,
              expandedMedia.isPhone == media.isPhone else { return nil }
        return media
    }
    private var expandedHeight: CGFloat {
        restBand + expandedContent.expandedHeight + (presentingMedia && outputVisible ? 32 : 0)
    }

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            let progress = expanded || presentation.expandedContentVisible ?
                min(1, max(0, (height - restBand - compact.extraCompactHeight) / max(1, expandedHeight - restBand))) : 0
            let pageProgress = min(1, max(0, (progress - 0.18) / 0.82))
            let compactProgress = min(1, max(0, (0.18 - progress) / 0.18))
            let reveal = sharedMediaArtwork != nil ?
                (expanded ? min(1, max(0, (progress - 0.06) / 0.40)) : progress * progress * (3 - 2 * progress)) :
                pageProgress * pageProgress * (3 - 2 * pageProgress)
            let compactOpacity = sharedMediaArtwork != nil ? 1 - reveal :
                compactProgress * compactProgress * (3 - 2 * compactProgress)
            let outline = NotchOutline(restHeight: restBand,
                                       physicalWidth: band > 0 && !controller.retainsStripCorners ? cutout : 0,
                                       compactWidth: controller.contourWidth(on: screenID, physicalWidth: cutout))
            ZStack(alignment: .top) {
                if showingWelcome {
                    NotchWelcomeView(reduceMotion: controller.reduceMotion, start: controller.actions.startWelcome)
                        .padding(.top, restBand)
                } else if compactOpacity > 0 {
                    Button { controller.primaryClick(on: screenID) } label: {
                        NotchCompactView(controller: controller, screenID: screenID, compact: compact, expanded: expanded,
                                         sharesArtwork: sharedMediaArtwork != nil, width: geometry.size.width,
                                         cutout: cutout, band: band, restBand: restBand)
                    }
                        .buttonStyle(.plain)
                        .frame(width: geometry.size.width, height: collapsedHeight)
                        .opacity(compactOpacity * stripContentOpacity(width: geometry.size.width))
                        .allowsHitTesting(!expanded && reveal < 0.4 && compact != .drop)
                        .accessibilityHidden(expanded)
                        .accessibilityLabel(compact.accessibilityTitle)
                        .accessibilityHint("Open PaperClip")
                        .accessibilityAction(named: Text("Settings")) { controller.actions.settings() }
                        .accessibilityAction(named: Text("History")) { controller.actions.history() }
                }
                if !showingWelcome && (expanded || reveal > 0) {
                    NotchExpandedView(controller: controller, screenID: screenID, expandedContent: expandedContent,
                                      expanded: expanded, outputVisible: outputVisible, sharesArtwork: sharedMediaArtwork != nil,
                                      expandedHeight: expandedHeight, cutout: cutout, band: band)
                        .scaleEffect(x: geometry.size.width / controller.expandedWidth(on: screenID),
                                     y: expanded && presentation.resizingMediaOutput ? 1 :
                                        max(geometry.size.width / controller.expandedWidth(on: screenID),
                                            height / max(1, expandedHeight)), anchor: .top)
                        .opacity(reveal)
                        .blur(radius: controller.swipeBlur)
                        .allowsHitTesting(expanded && reveal > 0.72)
                        .accessibilityHidden(!expanded)
                }

            }
            .frame(width: geometry.size.width, height: height, alignment: .top)
            .overlay(alignment: .topLeading) {
                if !showingWelcome, let media = sharedMediaArtwork {
                    NotchTransitionArtwork(
                        media: media, size: geometry.size, band: restBand, cutout: band > 0 ? max(0, cutout - 3) : 10,
                        expandedWidth: controller.expandedWidth(on: screenID), expandedHeight: expandedHeight,
                        compactWidth: controller.compactWidth(on: screenID, physicalWidth: cutout), compactHeight: collapsedHeight,
                        contentWidth: min(NotchDesign.contentWidth, controller.expandedWidth(on: screenID) - 72),
                        combinedDay: controller.preferences.idleActivity == .combined ?
                            controller.snapshot.calendar?.selectedDay.formatted(.dateTime.day()) : nil,
                        resizingOutput: expanded && presentation.resizingMediaOutput
                    )
                    .allowsHitTesting(false)
                }
            }
            .background(.black)
            .clipShape(outline)
            .overlay {
                if controller.preferences.outline {
                    outline.strokeBorder(.white.opacity(0.22), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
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
            if open {
                previousExpanded = activity
                previousOutput = controller.showsMediaOutput
            }
        }
        .onChange(of: controller.showsMediaOutput) { _, visible in
            if expanded { previousOutput = visible }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("PaperClip")
    }

    private func stripContentOpacity(width: CGFloat) -> Double {
        guard controller.retainsStripCorners || controller.retractingStrip else { return 1 }
        let full = controller.contourWidth(on: screenID, physicalWidth: cutout)
        let narrow = controller.retainsStripCorners
            ? NotchDesign.trackRetractionWidth(physicalWidth: cutout, compactWidth: full)
            : cutout
        return min(1, max(0, (width - narrow) / 14))
    }
}
