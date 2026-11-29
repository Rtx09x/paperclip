import SwiftUI

struct NotchCallContent: View {
    let call: NotchCall
    let action: (String, String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                NotchGlyph(call.state == .ringing ? "phone.arrow.down.left.fill" : "phone.fill", tint: notchMint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(call.title)
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(1)
                        .accessibilityLabel(call.title)
                    if let startedAt = call.startedAt, call.state == .active {
                        NotchCallTimer(startedAt: startedAt)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(notchSecondary)
                    } else if let number = call.number, number != call.title {
                        Text(number).font(.system(size: 12)).foregroundStyle(notchSecondary)
                    }
                }
            }
            HStack(spacing: 8) {
                if call.state == .ringing {
                    NotchTextButton("Decline", symbol: "phone.down.fill", tint: .red) {
                        action(call.id, "decline")
                    }.disabled(!call.actions.contains("decline"))
                    NotchTextButton("Answer", symbol: "phone.fill", prominent: true) {
                        action(call.id, "answer")
                    }.disabled(!call.actions.contains("answer"))
                } else if call.actions.contains("end") {
                    NotchTextButton("End Call", symbol: "phone.down.fill", tint: .red) {
                        action(call.id, "end")
                    }
                }
                Spacer()
            }
        }
    }
}

struct NotchTransferContent: View {
    let transfer: NotchTransfer
    let perform: (String, NotchTransferAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 9) {
                NotchGlyph(transfer.incoming ? "arrow.down.doc.fill" : "arrow.up.doc.fill", tint: notchMint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(transfer.name).font(.system(size: 14, weight: .semibold))
                        .lineLimit(1).truncationMode(.middle)
                    Text(transfer.detail ?? transfer.state.title)
                        .font(.system(size: 11)).foregroundStyle(notchSecondary)
                }
                Spacer()
                if transfer.state != .awaitingAcceptance {
                    Text(transfer.fraction, format: .percent.precision(.fractionLength(0)))
                        .font(.system(size: 15, weight: .semibold)).monospacedDigit()
                }
            }
            if transfer.state != .awaitingAcceptance { NotchProgress(fraction: transfer.fraction, color: notchMint, height: 4) }
            HStack(spacing: 8) {
                switch transfer.state {
                case .awaitingAcceptance:
                    transferButton("Decline", "xmark", .reject, transfer: transfer)
                    transferButton("Accept", "checkmark", .accept, transfer: transfer, prominent: true)
                case .paused:
                    transferButton("Resume", "play.fill", .resume, transfer: transfer, prominent: true)
                    transferButton("Cancel", "xmark", .cancel, transfer: transfer)
                case .running:
                    transferButton("Pause", "pause.fill", .pause, transfer: transfer)
                    transferButton("Cancel", "xmark", .cancel, transfer: transfer)
                case .waiting:
                    transferButton("Cancel", "xmark", .cancel, transfer: transfer)
                }
            }
        }
    }

    private func transferButton(_ title: String, _ symbol: String, _ action: NotchTransferAction,
                                transfer: NotchTransfer, prominent: Bool = false) -> some View {
        NotchTextButton(title, symbol: symbol, prominent: prominent) {
            perform(transfer.id, action)
        }
    }
}

private extension NotchTransfer.State {
    var title: String {
        switch self {
        case .running: return "Transferring"
        case .paused: return "Paused"
        case .waiting: return "Waiting for the other device"
        case .awaitingAcceptance: return "Accept this file?"
        }
    }
}
