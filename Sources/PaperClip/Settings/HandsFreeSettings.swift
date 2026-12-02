import SwiftUI

struct HandsFreeSettings: View {
    @ObservedObject var model: CompanionModel
    @ObservedObject var audio: HandsFreeAudio
    @ObservedObject var prefs: Preferences

    var body: some View {
        SettingsPanel("Call Audio") {
            SettingsSwitch(
                "Bluetooth call audio", detail: "Pair the phone in macOS Bluetooth settings first.",
                symbol: "headphones", isOn: $prefs.handsFreeAudio
            )
            if prefs.handsFreeAudio {
                SettingsRule()
                SettingsRow("System-paired phone", detail: description) {
                    Picker("System-paired phone", selection: Binding(
                        get: { audio.selectedGatewayID }, set: audio.selectGateway
                    )) {
                        Text("Choose a phone").tag(nil as String?)
                        ForEach(audio.gateways) { peer in
                            Text(peer.name).tag(Optional(peer.id))
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Button("Refresh") { audio.refreshGateways() }
                        .accessibilityLabel("Refresh paired devices")
                }
                if model.call?.state == .active {
                    SettingsRule()
                    SettingsRow("Route active call") {
                        Button("Route to Mac") { audio.routeToMac() }
                            .disabled(audio.selectedGatewayID == nil)
                        Button("Route to Phone") { audio.routeToPhone() }
                    }
                }
            }
        }
    }

    private var description: String? {
        switch audio.state {
        case .connecting: return "Connecting to the phone…"
        case .routingToMac: return "Requesting call audio…"
        case .scoConnected: return "Bluetooth audio link is open."
        case .returningToPhone: return "Returning call audio to phone…"
        case .gatewayConnected: return "Phone is handling call audio."
        case .failed(let failure): return failure.message
        case .ready, .disabled: return nil
        }
    }
}
