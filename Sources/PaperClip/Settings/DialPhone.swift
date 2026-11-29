import SwiftUI

struct DialPhone: View {
    @ObservedObject var model: CompanionModel
    @ViewState private var number = ""

    var body: some View {
        Section {
            LabeledContent("Phone number") {
                TextField("Phone number", text: $number, prompt: Text("Enter a number"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 210)
            }
            Button("Open Dialer on Phone") {
                if let digits = normalizedNumber { model.post(["type": "dial", "number": digits]) }
            }
            .disabled(normalizedNumber == nil || !model.link.isConnected)
        } header: {
            Text("Call from your phone")
        } footer: {
            Text("Android asks you to confirm the call in its dialer.")
        }
    }

    private var normalizedNumber: String? {
        let value = number.filter { ![" ", "(", ")", "-", "."].contains($0) }
        let digits = value.first == "+" ? value.dropFirst() : value[...]
        guard (2...20).contains(digits.count),
              digits.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return value
    }
}
