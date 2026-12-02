import SwiftUI

struct SettingsMainQuickTiles: View {
    @Binding var preferences: NotchPreferences

    var body: some View {
        SettingsPanel("Main quick tiles") {
            SettingsRow("Tile tint") {
                Picker("Tile tint", selection: tint) {
                    ForEach(NotchPreferences.MainTileTint.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            SettingsRule()
            VStack(alignment: .leading, spacing: 8) {
                Text("Show on Main")
                    .font(.system(size: 13))
                    .accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 9) {
                    ForEach(NotchMainTile.allCases) { tile in
                        Toggle(tile.rawValue, isOn: selection(for: tile))
                            .toggleStyle(.checkbox)
                    }
                }
                Text("Phone action tiles require pairing.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .modifier(SettingsRowPadding())
        }
    }

    private var tint: Binding<NotchPreferences.MainTileTint> {
        Binding(get: { preferences.mainTileTint ?? .mint }, set: { preferences.mainTileTint = $0 })
    }

    private func selection(for tile: NotchMainTile) -> Binding<Bool> {
        Binding {
            (preferences.mainTiles ?? NotchMainTile.defaults).contains(tile)
        } set: { enabled in
            var selected = Set(preferences.mainTiles ?? NotchMainTile.defaults)
            if enabled { selected.insert(tile) } else { selected.remove(tile) }
            preferences.mainTiles = NotchMainTile.allCases.filter { selected.contains($0) }
        }
    }
}
