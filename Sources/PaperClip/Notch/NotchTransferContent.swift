import SwiftUI

struct NotchTransferContent: View {
    let transfer: NotchTransfer
    let transfers: [NotchTransfer]
    let perform: (String, NotchTransferAction) -> Void
    let select: (String) -> Void
    let dismiss: () -> Void
    let reducedMotion: Bool

    var body: some View {
        VStack(spacing: 12) {
            metadata
            progress
            HStack(spacing: 12) {
                controls
            }
            .frame(maxWidth: .infinity)
            .frame(height: 33)
        }
        .frame(maxWidth: NotchDesign.contentWidth)
    }

    private var metadata: some View {
        HStack(spacing: 12) {
            Image(systemName: transfer.displaySymbol)
                .font(.system(size: 25, weight: .light))
                .foregroundStyle(transfer.state == .completed ? notchMint : .white.opacity(0.86))
                .frame(width: 37)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text(transfer.name)
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(transfer.name)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    fileMenu
                }
                .frame(height: 20)
                Text("\(status) · \(byteSummary)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(notchSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 43)
    }

    private var status: String {
        if let detail = transfer.detail, !detail.isEmpty { return detail }
        switch transfer.state {
        case .running:
            if transfer.transferredBytes == transfer.totalBytes { return "Finishing" }
            return transfer.incoming ? "Receiving from phone" : "Sending to phone"
        case .waiting: return "Waiting for phone"
        case .completed: return transfer.incoming ? "Received from phone" : "Sent to phone"
        default: return transfer.statusTitle
        }
    }

    private var progress: some View {
        HStack {
            if transfer.showsProgress {
                NotchHUDLevel(fraction: transfer.fraction, color: transfer.progressTint, showsNumber: true,
                              reducedMotion: reducedMotion, usesPercentSign: true, stretches: true)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(transfer.state == .running ? .white.opacity(0.84) : notchSecondary)
            }
        }
        .frame(height: 15)
    }

    private var byteSummary: String {
        let total = transfer.totalBytes.formatted(.byteCount(style: .file))
        guard transfer.showsProgress else { return total }
        let transferred = transfer.transferredBytes.formatted(.byteCount(style: .file))
        return "\(transferred) of \(total)"
    }

    @ViewBuilder
    private var controls: some View {
        switch transfer.state {
        case .awaitingAcceptance:
            button("Accept", "checkmark", .accept, primary: true)
            button("Decline", "xmark", .reject)
        case .paused:
            button("Resume", "play.fill", .resume, primary: true)
            button("Cancel", "xmark", .cancel)
        case .running:
            button("Pause", "pause.fill", .pause)
            button("Cancel", "xmark", .cancel)
        case .waiting:
            button("Cancel", "xmark", .cancel)
        case .completed:
            actionButton("Done", "checkmark", action: dismiss)
        }
    }

    @ViewBuilder
    private var fileMenu: some View {
        if transfers.count > 1 {
            Menu {
                ForEach(transfers) { item in
                    Button { select(item.id) } label: {
                        if item.id == transfer.id { Label(item.name, systemImage: "checkmark") }
                        else { Text(item.name) }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text("\(transfers.count) files")
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(notchSecondary)
                .frame(height: 30)
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("File transfers")
            .help("Show all file transfers")
        }
    }

    private func button(_ title: String, _ symbol: String, _ action: NotchTransferAction,
                        primary: Bool = false) -> some View {
        actionButton(title, symbol, primary: primary) { perform(transfer.id, action) }
    }

    private func actionButton(_ title: String, _ symbol: String, primary: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .accessibilityHidden(true)
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(primary ? notchMint : .white.opacity(0.79))
            .frame(width: 76, height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct NotchTransferStrip: View {
    let transfer: NotchTransfer
    let width: CGFloat
    let cutout: CGFloat
    let showsNumber: Bool
    let reducedMotion: Bool
    var otherHUD: NotchHUD? = nil

    var body: some View {
        NotchLevelStrip(width: width, cutout: cutout,
                        symbol: otherHUD?.symbol ?? transfer.displaySymbol, title: otherHUD?.title ?? title) {
            if transfer.showsProgress || transfer.state == .completed {
                NotchHUDLevel(fraction: transfer.fraction, color: transfer.progressTint, showsNumber: showsNumber,
                              reducedMotion: reducedMotion, usesPercentSign: true)
            } else {
                Text(transfer.state == .awaitingAcceptance ? "Review" : "Waiting")
                    .foregroundStyle(notchSecondary)
            }
        }
        .opacity(min(1, max(0, ((width - cutout) / 2 - 84) / 12)))
    }

    private var title: String {
        switch transfer.state {
        case .awaitingAcceptance: return "Incoming"
        case .waiting where !transfer.showsProgress: return transfer.directionTitle
        default: return transfer.statusTitle
        }
    }
}

struct NotchDropStrip: View {
    static let wingWidth: CGFloat = 116

    let isLink: Bool
    let width: CGFloat
    let cutout: CGFloat

    var body: some View {
        let wing = max(0, (width - cutout) / 2)
        HStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: isLink ? "link" : "doc")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(notchMint)
                Text(isLink ? "Open link" : "Send files")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.leading, 24)
            .padding(.trailing, 12)
            .frame(width: wing)

            Color.clear.frame(width: cutout)

            Text(isLink ? "On phone" : "To phone")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.72))
                .padding(.leading, 12)
                .padding(.trailing, 24)
                .frame(width: wing)
        }
        .lineLimit(1)
        .frame(maxHeight: .infinity)
        .opacity(min(1, max(0, (wing - 94) / 18)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isLink ? "Open link on phone" : "Send files to phone")
    }
}

private extension NotchTransfer {
    var progressTint: Color {
        state == .running || state == .completed ? notchMint : notchSecondary
    }

    var displaySymbol: String {
        if state == .completed { return "checkmark.circle" }
        return incoming ? "arrow.down.doc" : "arrow.up.doc"
    }
}
