import SwiftUI

struct SettingsAboutPage: View {
    let showWelcome: () -> Void

    private var version: String {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(version) (\(build))"
    }

    var body: some View {
        SettingsPage {
            SettingsPanel {
                SettingsRow("PaperClip", detail: "A standalone Mac notch with an optional Android companion.", symbol: "paperclip", tint: .teal) {}
                SettingsRule()
                SettingsRow("Version") { Text(version).foregroundStyle(.secondary) }
                SettingsRule()
                SettingsRow("Setup") { Button("Show Welcome", action: showWelcome) }
            }
            SettingsPanel("Support") {
                Link(destination: URL(string: "https://buymeacoffee.com/rtx09x")!) {
                    if let badge = Bundle.main.image(forResource: "BuyMeACoffee") {
                        Image(nsImage: badge).resizable().scaledToFit().frame(height: 38)
                    } else {
                        Text("Buy me a coffee")
                    }
                }
                .accessibilityLabel("Buy me a coffee")
                .modifier(SettingsRowPadding())
            }
            SettingsPanel("Open-source acknowledgements") {
                licence("DynamicLanding", description: "Notch geometry and presentation primitives · MIT",
                        url: "https://github.com/bring-shrubbery/dynamic-landing",
                        resource: "DynamicLanding-LICENSE", fileExtension: "txt")
                SettingsRule()
                licence("MediaRemoteAdapter", description: "Mac Now Playing integration · BSD 3-Clause",
                        url: "https://github.com/ungive/mediaremote-adapter",
                        resource: "LICENSE", subdirectory: "MediaRemoteAdapter")
            }
        }
    }

    private func licence(_ title: String, description: String, url: String,
                         resource: String, fileExtension suffix: String? = nil,
                         subdirectory: String? = nil) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 12) {
                if let link = URL(string: url) {
                    Link("Source repository", destination: link)
                }
                if let file = Bundle.main.url(forResource: resource, withExtension: suffix,
                                              subdirectory: subdirectory),
                   let text = try? String(contentsOf: file, encoding: .utf8) {
                    ScrollView {
                        Text(text).font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 220)
                }
            }
            .padding(.top, 10)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(description).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .modifier(SettingsRowPadding())
    }
}
