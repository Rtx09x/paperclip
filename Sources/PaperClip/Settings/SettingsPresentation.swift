import AppKit
import SwiftUI

private struct SettingsSectionTint: EnvironmentKey {
    static let defaultValue = Color.accentColor
}

private struct SettingsReduceTransparency: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var settingsSectionTint: Color {
        get { self[SettingsSectionTint.self] }
        set { self[SettingsSectionTint.self] = newValue }
    }

    var settingsReduceTransparency: Bool {
        get { self[SettingsReduceTransparency.self] }
        set { self[SettingsReduceTransparency.self] = newValue }
    }
}

struct SettingsWindowMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let material = NSVisualEffectView()
        material.material = .sidebar
        material.blendingMode = .behindWindow
        material.state = .followsWindowActiveState
        return material
    }

    func updateNSView(_ material: NSVisualEffectView, context: Context) {}
}

struct SettingsSidebarRow: View {
    let section: SettingsSection

    var body: some View {
        Label {
            Text(section.title)
                .font(.system(size: 14))
        } icon: {
            SettingsIconTile(symbol: section.symbol, tint: section.tint, side: 20)
        }
        .frame(minHeight: 29, alignment: .leading)
    }
}

struct SettingsPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) { content }
                .frame(maxWidth: 690, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity, alignment: .top)
        }
        .scrollContentBackground(.hidden)
        .clipped()
    }
}

private struct SettingsIconTile: View {
    let symbol: String
    let tint: Color
    let side: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.29)
        shape
            .fill(tint.gradient)
            .overlay {
                PaperClipMark.symbol(symbol, size: side * 0.49)
                    .font(.system(size: side * 0.49, weight: .semibold))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(.white)
            }
            .overlay {
                shape.strokeBorder(.white.opacity(0.16), lineWidth: 0.75)
            }
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}

struct SettingsPanel<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String?
    @ViewBuilder let content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.leading, 14)
            }
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    let frame = RoundedRectangle(cornerRadius: 15)
                    frame.fill(.white.opacity(colorScheme == .dark ? 0.053 : 0.50))
                        .overlay {
                            frame.strokeBorder(
                                colorScheme == .dark ? .white.opacity(0.045) : .black.opacity(0.075),
                                lineWidth: 0.6
                            )
                        }
                }
        }
    }
}

struct SettingsRow<Control: View>: View {
    let title: String
    let detail: String?
    let symbol: String?
    let tint: Color?
    @ViewBuilder let control: Control

    init(_ title: String, detail: String? = nil, symbol: String? = nil, tint: Color? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.tint = tint
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 12) {
            SettingsRowLabel(title: title, detail: detail, symbol: symbol, tint: tint)
                .layoutPriority(1)
            Spacer(minLength: 5)
            HStack(spacing: 7) { control }
        }
        .modifier(SettingsRowPadding())
    }
}

struct SettingsSwitch: View {
    let title: String
    let detail: String?
    let symbol: String?
    let tint: Color?
    @Binding var isOn: Bool

    init(_ title: String, detail: String? = nil, symbol: String? = nil, tint: Color? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.tint = tint
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            SettingsRowLabel(title: title, detail: detail, symbol: symbol, tint: tint)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.regular)
        .modifier(SettingsRowPadding())
    }
}

struct SettingsSlider: View {
    let title: String
    let detail: String
    let range: ClosedRange<Double>
    let readout: String
    @Binding var value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                SettingsRowLabel(title: title, detail: detail, symbol: nil, tint: nil)
                Spacer()
                Text(readout)
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range) { Text(title) }
                .labelsHidden()
                .accessibilityValue(readout)
        }
        .modifier(SettingsRowPadding())
    }
}

private struct SettingsRowLabel: View {
    @Environment(\.settingsSectionTint) private var sectionTint
    let title: String
    let detail: String?
    let symbol: String?
    let tint: Color?

    var body: some View {
        HStack(spacing: 12) {
            if let symbol {
                SettingsIconTile(symbol: symbol, tint: tint ?? sectionTint, side: 25)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

struct SettingsRowPadding: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(minHeight: 29, alignment: .center)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
    }
}

struct SettingsRule: View {
    var body: some View {
        Divider().opacity(0.65).padding(.horizontal, 12)
    }
}

struct SettingsToolbarGlass<Content: View>: View {
    let reducesTransparency: Bool
    @ViewBuilder let content: Content

    var body: some View {
        if #available(macOS 26.0, *), !reducesTransparency {
            content.glassEffect(.regular, in: .capsule)
        } else {
            content.background(Color(nsColor: .controlBackgroundColor), in: .capsule)
        }
    }
}

struct SettingsPrimaryAction: View {
    @Environment(\.settingsReduceTransparency) private var reduceTransparency
    let title: String
    let action: () -> Void

    var body: some View {
        if #available(macOS 26.0, *), !reduceTransparency {
            Button(title, action: action).buttonStyle(.glassProminent)
        } else {
            Button(title, action: action).buttonStyle(.borderedProminent)
        }
    }
}

