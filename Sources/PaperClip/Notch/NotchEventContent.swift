import SwiftUI

struct NotchCallContent: View {
    let call: NotchCall
    let action: (String, String) -> Void

    var body: some View {
        HStack(spacing: 10) {
            if let data = call.photo, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: 35, height: 35).clipShape(Circle()).accessibilityHidden(true)
            } else {
                Image(systemName: "person.crop.circle.fill")
                .font(.system(size: 35))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white.opacity(0.85), Color(white: 0.28))
                .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(call.sourceApp.map { "\($0) call" } ?? (call.state == .ringing ? "Incoming call" : "On call"))
                    if call.state == .active, let start = call.startedAt {
                        NotchCallTimer(startedAt: start)
                    }
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(notchSecondary)
                Text(call.title)
                    .font(.system(size: 16, weight: .semibold))
                    .lineLimit(1).truncationMode(.tail)
                if let number = call.number, number != call.title {
                    Text(number).font(.caption).foregroundStyle(notchSecondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 9) {
                if call.state == .ringing {
                    callButton("Decline", "decline", "phone.down.fill", .red)
                    callButton("Answer", "answer", "phone.fill", .green)
                } else {
                    callButton("End call", "end", "phone.down.fill", .red)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func callButton(_ label: String, _ command: String, _ symbol: String, _ tint: Color) -> some View {
        if call.actions.contains(command) {
            Button { action(call.id, command) } label: {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(tint, in: Circle())
            }
            .buttonStyle(.plain)
            .help(label)
            .accessibilityLabel(label)
        }
    }
}
