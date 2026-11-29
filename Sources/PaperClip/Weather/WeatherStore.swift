import Combine
import Foundation

@MainActor
final class WeatherStore: ObservableObject {
    @Published private(set) var isEnabled: Bool
    @Published private(set) var place: WeatherPlace?
    @Published private(set) var caption: String?

    private let defaults: UserDefaults
    private var calendarVisible = false
    private var lastSuccess: Date?
    private var lastFailure: Date?
    private var request: Task<Void, Never>?

    private static let enabledKey = "notch.weather.enabled"
    private static let placeKey = "notch.weather.place"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        if let data = defaults.data(forKey: Self.placeKey) {
            place = try? JSONDecoder().decode(WeatherPlace.self, from: data)
        }
    }

    deinit {
        request?.cancel()
    }

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        defaults.set(enabled, forKey: Self.enabledKey)
        if !enabled { clearWeather() }
        refreshIfNeeded()
    }

    func select(_ place: WeatherPlace?) {
        guard place?.id != self.place?.id else { return }
        clearWeather()
        self.place = place
        if let place, let data = try? JSONEncoder().encode(place) {
            defaults.set(data, forKey: Self.placeKey)
        } else {
            defaults.removeObject(forKey: Self.placeKey)
        }
        refreshIfNeeded()
    }

    func setCalendarVisible(_ visible: Bool) {
        guard visible != calendarVisible else { return }
        calendarVisible = visible
        if visible { refreshIfNeeded() }
    }

    func refreshIfNeeded() {
        guard calendarVisible, isEnabled, let place else { return }
        if let lastSuccess {
            let age = Date().timeIntervalSince(lastSuccess)
            if (0..<15 * 60).contains(age) { return }
            if age >= 60 * 60 || age < 0 {
                caption = nil
                self.lastSuccess = nil
            }
        }
        guard request == nil else { return }
        if let lastFailure, (0..<60).contains(Date().timeIntervalSince(lastFailure)) { return }

        request = Task { [weak self] in
            do {
                let caption = try await OpenMeteo.caption(for: place)
                guard let self, !Task.isCancelled else { return }
                self.lastSuccess = Date()
                self.lastFailure = nil
                if self.caption != caption { self.caption = caption }
                self.request = nil
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.lastFailure = Date()
                self.request = nil
            }
        }
    }

    private func clearWeather() {
        request?.cancel()
        request = nil
        lastSuccess = nil
        lastFailure = nil
        if caption != nil { caption = nil }
    }
}
