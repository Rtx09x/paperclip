import AppKit
import SwiftUI

struct SettingsFilesPage: View {
    let model: CompanionModel
    @ObservedObject var link: MacLink
    @ObservedObject var transfers: FileTransfers

    var body: some View {
        SettingsPage {
            SettingsPanel("Receiving") {
                SettingsRow("Save received files to", symbol: "folder") {
                    Button(transfers.destination.lastPathComponent) {
                        NSWorkspace.shared.open(transfers.destination)
                    }
                    .buttonStyle(.link)
                    Button("Change…") { model.chooseDestination() }
                }
                SettingsRule()
                SettingsSwitch("Automatically accept files from your paired phone", symbol: "arrow.down.circle", isOn: $transfers.autoAccept)
            }
            SettingsPanel("Sending") {
                SettingsSwitch(
                    "Watch the Send folder", detail: "Copy new files to your phone and keep the originals on this Mac.",
                    symbol: "folder.badge.plus", isOn: $transfers.watchSendFolder
                )
                SettingsRule()
                SettingsRow("Send files now", detail: link.route == .wifi ? nil : "Files will wait for your phone to connect over Wi‑Fi.", symbol: "arrow.up.doc") {
                    Button("Choose Files…") { model.chooseFiles() }.disabled(link.peerName == nil)
                }
                if let error = transfers.lastError {
                    SettingsRule()
                    SettingsRow("Transfer issue", detail: error, symbol: "exclamationmark.circle") { EmptyView() }
                }
            }
        }
    }
}
