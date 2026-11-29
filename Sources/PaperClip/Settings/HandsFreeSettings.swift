import SwiftUI

struct HandsFreeSettings: View {
    @ObservedObject var model: CompanionModel
    @ObservedObject var audio: HandsFreeAudio
    @ObservedObject var prefs: Preferences

    var body: some View {
        Section {
            Toggle("Allow Bluetooth call audio on this Mac", isOn: $prefs.handsFreeAudio)
            if prefs.handsFreeAudio {
                Picker("System-paired phone", selection: Binding(
                    get: { audio.selectedGatewayID }, set: audio.selectGateway
                )) {
                    Text("Choose a phone").tag(nil as String?)
                    ForEach(audio.gateways) { peer in
                        Text(peer.name).tag(Optional(peer.id))
                    }
                }
                Button("Refresh Paired Devices") { audio.refreshGateways() }
                if model.call?.state == .active {
                    HStack {
                        Button("Route to Mac") { audio.routeToMac() }
                            .disabled(audio.selectedGatewayID == nil)
                        Button("Route to Phone") { audio.routeToPhone() }
                    }
                }
                if let description {
                    Text(description).font(.callout).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Call audio")
        } footer: {
            if prefs.handsFreeAudio {
                Text("Pair your phone in macOS Bluetooth settings first. Audio routing depends on the phone and Mac supporting hands-free calls together.")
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
