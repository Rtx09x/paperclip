import SwiftUI

@MainActor
struct WeatherSettings: View {
    @ObservedObject var weather: WeatherStore
    @ObservedObject var prefs: Preferences

    @ViewState private var query = ""
    @ViewState private var searchRequest: SearchRequest?
    @ViewState private var results: [WeatherPlace] = []
    @ViewState private var status: String?

    private struct SearchRequest: Equatable {
        let id = UUID()
        let query: String
    }

    var body: some View {
        SettingsPage {
            citySettings
            SettingsPanel("Show current weather in") {
                SettingsSwitch(
                    "Calendar", detail: prefs.calendar ? "Show conditions on today’s date in the notch." : "Turn on Calendar in the notch to see conditions there.",
                    symbol: "calendar", tint: .blue, isOn: $prefs.calendarWeather
                )
                SettingsRule()
                SettingsSwitch(
                    "Lock Screen", detail: LockScreenOverlay.isSupported ? "Show conditions while your Mac is locked." : "Unavailable on this version of macOS.",
                    symbol: "lock.fill", tint: .purple, isOn: $prefs.lockScreenWeather
                )
                .disabled(!LockScreenOverlay.isSupported)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("PaperClip sends your city search and your chosen city’s coordinates to Open-Meteo.")
                Text("Conditions adapted from [Open-Meteo](https://open-meteo.com/) ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)). City data from [GeoNames](https://www.geonames.org/).")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
        }
        .task(id: searchRequest) { [searchRequest] in
            guard let searchRequest else { return }
            do {
                let matches = try await OpenMeteo.search(searchRequest.query)
                guard !Task.isCancelled, self.searchRequest == searchRequest else { return }
                results = matches
                if matches.isEmpty { status = "No matching cities." }
            } catch {
                guard !Task.isCancelled, self.searchRequest == searchRequest else { return }
                status = "Couldn’t search for cities. Try again."
            }
            self.searchRequest = nil
        }
        .onChange(of: previewsWeather, initial: true) { _, visible in weather.setPreviewVisible(visible) }
        .onDisappear {
            weather.setPreviewVisible(false)
            clearSearch()
        }
    }

    private var citySettings: some View {
        SettingsPanel("City") {
            if let place = weather.place {
                SettingsRow(place.label, detail: previewsWeather ? weather.display?.caption : nil, symbol: "mappin") {
                    Button("Remove City") { weather.select(nil) }
                }
                SettingsRule()
            }
            SettingsRow(weather.place == nil ? "Choose a city" : "Change city") {
                TextField("City name", text: $query, prompt: Text("City name"))
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 180)
                    .onSubmit { search() }
                Button("Search", action: search)
                    .disabled(!canSearch)
            }
            if searchRequest != nil {
                SettingsRule()
                ProgressView("Searching…").controlSize(.small)
                    .modifier(SettingsRowPadding())
            }
            if let status {
                SettingsRule()
                Text(status).font(.callout).foregroundStyle(.secondary)
                    .modifier(SettingsRowPadding())
            }
            ForEach(results) { place in
                SettingsRule()
                Button(place.label) {
                    weather.select(place)
                    clearSearch()
                }
                .buttonStyle(.link)
                .modifier(SettingsRowPadding())
            }
        }
    }

    private var previewsWeather: Bool {
        (prefs.calendar && prefs.calendarWeather) || (LockScreenOverlay.isSupported && prefs.lockScreenWeather)
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSearch: Bool { (2...100).contains(trimmedQuery.count) && searchRequest == nil }

    private func search() {
        guard canSearch else { return }
        results = []
        status = nil
        searchRequest = SearchRequest(query: trimmedQuery)
    }

    private func clearSearch() {
        query = ""
        searchRequest = nil
        results = []
        status = nil
    }
}
