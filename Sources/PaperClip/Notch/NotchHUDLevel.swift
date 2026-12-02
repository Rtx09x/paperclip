import SwiftUI

/// Continuous level meter and directional number roll shared by sound, display and transfers.
struct NotchHUDLevel: View {
    let fraction: Double
    let color: Color
    let showsNumber: Bool
    let reducedMotion: Bool
    var usesPercentSign = false
    var stretches = false

    private var level: Int { Int((min(1, max(0, fraction)) * 100).rounded()) }

    private var numberLabel: String {
        if usesPercentSign { return (Double(level) / 100).formatted(.percent.precision(.fractionLength(0))) }
        return level.formatted(.number)
    }

    private static let wingPadding: CGFloat = 16
    private static let numberWidth: CGFloat = 25
    private static let spacing: CGFloat = 5

    private static func barWidth(showsNumber: Bool, usesPercentSign: Bool = false) -> CGFloat {
        if !showsNumber { return 64 }
        return usesPercentSign ? 33 : 40
    }

    // Fit equal wings around the physical cutout to the wider of the label and meter.
    static func stripWidth(cutout: CGFloat, showsNumber: Bool) -> CGFloat {
        let meterWidth = barWidth(showsNumber: showsNumber) + (showsNumber ? spacing + numberWidth : 0)
        return cutout + 2 * (meterWidth + wingPadding * 2)
    }

    var body: some View {
        HStack(spacing: Self.spacing) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(color.opacity(0.18))
                    Capsule().fill(color)
                        .frame(width: geometry.size.width * CGFloat(level) / 100)
                        .background {
                            Capsule().fill(color)
                                .blur(radius: 2.5 + 1.5 * fraction)
                                .opacity(level == 0 ? 0 : 0.48 + 0.22 * fraction)
                        }
                }
                .animation(reducedMotion ? nil : .easeOut(duration: 0.16), value: level)
            }
            .frame(width: stretches ? nil : Self.barWidth(showsNumber: showsNumber, usesPercentSign: usesPercentSign),
                   height: 5)
            if showsNumber {
                Text(numberLabel)
                    .monospacedDigit()
                    .fixedSize(horizontal: true, vertical: false)
                    .contentTransition(.numericText(value: Double(level)))
                    .animation(reducedMotion ? nil : .easeOut(duration: 0.16), value: level)
                    .frame(width: Self.numberWidth + (usesPercentSign ? 7 : 0))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Level")
        .accessibilityValue("\(level) percent")
    }
}

/// Equal leading and trailing wings, centered outside the camera cutout.
struct NotchLevelStrip<Readout: View>: View {
    let width: CGFloat
    let cutout: CGFloat
    let symbol: String
    let title: String
    var symbolTint = Color.white
    @ViewBuilder let readout: Readout

    var body: some View {
        let wing = max(0, (width - cutout) / 2)
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(symbolTint)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
            }
            .padding(.leading, NotchDesign.compactTopCorner)
            .frame(width: wing)
            .frame(maxHeight: .infinity)
            .clipped()
            Color.clear.frame(width: cutout)
            readout
                .padding(.trailing, NotchDesign.compactTopCorner)
                .frame(width: wing)
                .frame(maxHeight: .infinity)
                .clipped()
        }
        .font(.system(size: 11, weight: .semibold))
        .lineLimit(1)
    }
}
