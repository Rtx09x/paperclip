import SwiftUI

struct DialPhone: View {
    @ObservedObject var model: CompanionModel
    @ViewState private var number = ""

    var body: some View {
        SettingsPanel("Calls") {
            SettingsRow("Dial from your phone", detail: "Open the notification on Android, then confirm the call in its dialer.", symbol: "phone") { EmptyView() }
            SettingsRule()
            HStack(spacing: 10) {
                TextField("Phone number", text: $number, prompt: Text("Phone number"))
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: .infinity)
                Button("Send to Dialer") {
                    if let destination = PhoneDialNumber(number) { model.preparePhoneDial(destination) }
                }
                .fixedSize()
                .disabled(PhoneDialNumber(number) == nil || model.link.route != .wifi)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

}
