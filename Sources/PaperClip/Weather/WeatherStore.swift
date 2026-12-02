import Combine
import Foundation

struct WeatherDisplay: Equatable {
    let city: String
    let conditions: String?
    let isUnavailable: Bool

    var caption: String { conditions ?? (isUnavailable ? "Weather unavailable" : "Loading weather…") }
}

@MainActor
final class WeatherStore: ObservableObject {
    @Published private(set) var place: WeatherPlace?
    @Published private var conditions: String?
    @Published private var isUnavailable = false

    var display: WeatherDisplay? {
        place.map { WeatherDisplay(city: $0.name, conditions: conditions, isUnavailable: isUnavailable) }
    }

    private let defaults: UserDefaults
    private var calendarVisible = false
    private var lockScreenVisible = false
    private var previewVisible = false
    private var sleeping = false
    private var refreshTimer: Timer?
    private var lastSuccess: Date?
    private var lastFailure: Date?
    private var request: Task<Void, Never>?

    private static let placeKey = "notch.weather.place"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.placeKey) {
            place = try? JSONDecoder().decode(WeatherPlace.self, from: data)
        }
    }

    deinit {
        request?.cancel()
        refreshTimer?.invalidate()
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
        refreshIfNeeded()
    }

    func setLockScreenVisible(_ visible: Bool) {
        guard visible != lockScreenVisible else { return }
        lockScreenVisible = visible
        refreshIfNeeded()
    }

    func setPreviewVisible(_ visible: Bool) {
        guard visible != previewVisible else { return }
        previewVisible = visible
        refreshIfNeeded()
    }

    func setSleeping(_ sleeping: Bool) {
        guard sleeping != self.sleeping else { return }
        self.sleeping = sleeping
        refreshIfNeeded()
    }

    private func refreshIfNeeded() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        guard !sleeping, calendarVisible || lockScreenVisible || previewVisible, let place else {
            request?.cancel()
            request = nil
            return
        }
        if let lastSuccess {
            let age = Date().timeIntervalSince(lastSuccess)
            if (0..<15 * 60).contains(age) {
                scheduleRefresh(after: 15 * 60 - age)
                return
            }
            if age >= 60 * 60 || age < 0 {
                conditions = nil
                self.lastSuccess = nil
            }
        }
        guard request == nil else { return }
        if let lastFailure, (0..<60).contains(Date().timeIntervalSince(lastFailure)) {
            scheduleRefresh(after: 60 - Date().timeIntervalSince(lastFailure))
            return
        }

        request = Task { [weak self] in
            do {
                let conditions = try await OpenMeteo.caption(for: place)
                guard let self, !Task.isCancelled else { return }
                self.lastSuccess = Date()
                self.lastFailure = nil
                if self.conditions != conditions { self.conditions = conditions }
                if self.isUnavailable { self.isUnavailable = false }
                self.request = nil
                self.refreshIfNeeded()
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.lastFailure = Date()
                if !self.isUnavailable { self.isUnavailable = true }
                self.request = nil
                self.refreshIfNeeded()
            }
        }
    }

    private func clearWeather() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        request?.cancel()
        request = nil
        lastSuccess = nil
        lastFailure = nil
        if conditions != nil { conditions = nil }
        if isUnavailable { isUnavailable = false }
    }

    private func scheduleRefresh(after interval: TimeInterval) {
        let timer = Timer(timeInterval: max(1, interval), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshIfNeeded() }
        }
        timer.tolerance = min(30, max(1, interval * 0.1))
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }
}
