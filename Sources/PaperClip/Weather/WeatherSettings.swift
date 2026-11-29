import SwiftUI

@MainActor
struct WeatherSettings: View {
    @ObservedObject var weather: WeatherStore

    @ViewState private var query = ""
    @ViewState private var searchRequest: SearchRequest?
    @ViewState private var results: [WeatherPlace] = []
    @ViewState private var status: String?

    private struct SearchRequest: Equatable {
        let id = UUID()
        let query: String
    }

    var body: some View {
        Section {
            Toggle("Show current weather in Calendar", isOn: Binding(
                get: { weather.isEnabled },
                set: { enabled in
                    if !enabled { clearSearch() }
                    weather.setEnabled(enabled)
                }
            ))
            if weather.isEnabled {
                if let place = weather.place {
                    LabeledContent("City") {
                        HStack {
                            Text(place.label)
                            Button("Remove City") { weather.select(nil) }
                        }
                    }
                }
                HStack {
                    TextField("City name", text: $query, prompt: Text("Search for a city"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { search() }
                    Button("Search", action: search)
                        .disabled(!canSearch)
                }
                if searchRequest != nil {
                    ProgressView("Searching…").controlSize(.small)
                }
                if let status {
                    Text(status).font(.callout).foregroundStyle(.secondary)
                }
                ForEach(results) { place in
                    Button(place.label) {
                        weather.select(place)
                        clearSearch()
                    }
                    .buttonStyle(.link)
                }
            }
        } header: {
            Text("Weather")
        } footer: {
            if weather.isEnabled {
                VStack(alignment: .leading, spacing: 4) {
                    Text("PaperClip sends your search and your chosen city’s coordinates to Open-Meteo.")
                    Text("Conditions adapted from [Open-Meteo](https://open-meteo.com/) ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)). City data from [GeoNames](https://www.geonames.org/).")
                }
            }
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
        .onDisappear(perform: clearSearch)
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
