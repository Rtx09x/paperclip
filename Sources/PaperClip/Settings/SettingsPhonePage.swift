import SwiftUI

struct SettingsPhonePage: View {
    @ObservedObject var model: CompanionModel
    @ObservedObject var link: MacLink
    @ObservedObject var prefs: Preferences
    @ViewState private var confirmUnpair = false

    var body: some View {
        SettingsPage {
            if let name = model.displayedPhoneName {
                pairedPhone(name)

                SettingsPanel("Connection") {
                    SettingsSwitch(
                        "Use Bluetooth when Wi‑Fi is unavailable",
                        detail: prefs.bluetooth ? link.bluetoothStatusMessage : "Keep nearby controls available when the phone loses Wi‑Fi.",
                        symbol: "antenna.radiowaves.left.and.right",
                        isOn: $prefs.bluetooth
                    )
                }

                DialPhone(model: model)
                SettingsPhoneFeatures(model: model, link: link, prefs: prefs)
            } else if link.pairingCredentialLocked {
                SettingsPanel("Saved pairing") {
                    SettingsRow("Unlock saved pairing", detail: link.statusMessage, symbol: "key") {
                        SettingsPrimaryAction(title: "Authorize…") { link.authorizeSavedPairing() }
                    }
                    SettingsRule()
                    SettingsRow("Forget this phone") {
                        forgetButton
                    }
                }
            } else if link.pairingVisible {
                SettingsPanel("Pair an Android phone") {
                    PairingCard(link: link)
                }
            } else if link.pairingResolved {
                SettingsPanel {
                    SettingsRow(
                        "Connect your phone",
                        detail: "Pair an Android phone to receive notifications, control calls, and transfer files.",
                        symbol: "qrcode.viewfinder"
                    ) {
                        SettingsPrimaryAction(title: "Pair a Phone…") { link.setPairingVisible(true) }
                    }
                }
            } else {
                ProgressView("Checking for a saved pairing…")
                    .padding()
            }
        }
        .alert("Forget this phone?", isPresented: $confirmUnpair) {
            Button("Forget Phone", role: .destructive) { model.unpair() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("PaperClip will clear the pairing, transfer history, and notification history. Downloaded files will stay on this Mac.")
        }
    }

    private func pairedPhone(_ name: String) -> some View {
        SettingsPanel {
            SettingsRow(
                name,
                detail: link.isConnected ? nil : "Open PaperClip on your phone to reconnect.",
                symbol: "iphone"
            ) {
                VStack(alignment: .trailing, spacing: 3) {
                    Label(link.connectionLabel, systemImage: connectionSymbol)
                        .font(.callout.weight(.medium))
                    if let seen = link.lastSeen, !link.isConnected {
                        Text("\(seen, style: .relative) ago")
                            .font(.caption)
                    }
                }
                .foregroundStyle(.secondary)
                .fixedSize()
            }
            if let status = link.statusMessage {
                SettingsRule()
                SettingsRow("Connection status", detail: status) {}
            }
            if let battery = model.phoneBattery {
                SettingsRule()
                SettingsRow("Phone battery", symbol: "battery.50percent") {
                    Text("\(battery)%\(model.phoneCharging ? " · Charging" : "")")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            SettingsRule()
            SettingsRow("Display name") {
                TextField("Display name", text: $prefs.phoneName, prompt: Text(link.peerName ?? "Android phone"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 190)
            }
            SettingsRule()
            SettingsRow("Actions") {
                Button("Check Connection") { link.checkNow() }
                Button(model.phoneRinging || model.ringingLocally ? "Stop Ringing" : "Ring Phone") {
                    model.togglePhoneRing()
                }
                .disabled(!link.isConnected && !model.ringingLocally)
                forgetButton
            }
        }
    }

    private var connectionSymbol: String {
        switch link.route {
        case .wifi: return "wifi"
        case .bluetooth: return "antenna.radiowaves.left.and.right"
        case nil: return "iphone.slash"
        }
    }

    private var forgetButton: some View {
        Button("Forget Phone…", role: .destructive) { confirmUnpair = true }
    }
}
