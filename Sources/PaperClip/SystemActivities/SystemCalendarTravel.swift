import CoreLocation
import MapKit

@MainActor
final class SystemCalendarTravel: NSObject, @preconcurrency CLLocationManagerDelegate {
    struct Destination: Hashable {
        let eventID: String
        let arrival: Date
        let latitude: Double
        let longitude: Double

        init?(eventID: String, arrival: Date, coordinate: CLLocationCoordinate2D) {
            guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
            self.eventID = eventID
            self.arrival = arrival
            latitude = coordinate.latitude
            longitude = coordinate.longitude
        }
    }

    static let lookAhead: TimeInterval = 4 * 3600
    private static let refreshInterval: TimeInterval = 20 * 60

    var onEstimatesChanged: (() -> Void)?
    var onAccessChanged: ((SystemCalendarLocationAccess) -> Void)?

    private struct Estimate {
        let travelTime: TimeInterval?
        let refreshAfter: Date
    }

    private var mode: SystemCalendarTravelMode = .off
    private var manager: CLLocationManager?
    private var access: SystemCalendarLocationAccess = .inactive
    private var candidates: [Destination] = []
    private var estimates: [Destination: Estimate] = [:]
    private var origin: CLLocation?
    private var locationPending = false
    private var locationRetryAfter = Date.distantPast
    private var route: MKDirections?
    private var routeDestination: Destination?
    private var routeID: UUID?

    func setMode(_ mode: SystemCalendarTravelMode) {
        guard mode != self.mode else { return }
        self.mode = mode
        cancelRoute()
        estimates.removeAll()
        guard mode != .off else {
            clearCandidates()
            manager?.delegate = nil
            manager = nil
            publishAccess(.inactive)
            return
        }
        if manager == nil {
            let manager = CLLocationManager()
            manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            self.manager = manager
            manager.delegate = self
        }
        if let manager { updateAuthorization(manager) }
    }

    func requestAccess() {
        guard let manager, manager.authorizationStatus == .notDetermined else { return }
        manager.requestWhenInUseAuthorization()
    }

    func refresh(candidates: [Destination], now: Date) -> Date? {
        guard let manager, isAuthorized(manager) else { return nil }
        guard !candidates.isEmpty else {
            clearCandidates()
            publishAccess(.available)
            return nil
        }
        self.candidates = candidates
        let active = Set(candidates)
        estimates = estimates.filter { active.contains($0.key) }
        if let routeDestination, !active.contains(routeDestination) { cancelRoute() }

        if route == nil && !locationPending,
           let destination = candidates.first(where: { (estimates[$0]?.refreshAfter ?? .distantPast) <= now }) {
            if let origin, now.timeIntervalSince(origin.timestamp) < Self.refreshInterval {
                calculate(origin: origin, destination: destination)
            } else if now >= locationRetryAfter {
                locationPending = true
                manager.requestLocation()
            }
        }

        if route != nil || locationPending { return nil }
        if locationRetryAfter > now { return locationRetryAfter }
        return estimates.values.map(\.refreshAfter).filter { $0 > now }.min()
    }

    func estimate(for destination: Destination) -> TimeInterval? {
        estimates[destination]?.travelTime
    }

    private func calculate(origin: CLLocation, destination: Destination) {
        let request = MKDirections.Request()
        request.source = mapItem(at: origin)
        request.destination = mapItem(at: CLLocation(latitude: destination.latitude, longitude: destination.longitude))
        request.arrivalDate = destination.arrival
        switch mode {
        case .off: return
        case .driving: request.transportType = .automobile
        case .walking: request.transportType = .walking
        case .transit: request.transportType = .transit
        }

        let route = MKDirections(request: request)
        let routeID = UUID()
        self.route = route
        self.routeID = routeID
        routeDestination = destination
        route.calculateETA { [weak self] response, _ in
            let travelTime = response?.expectedTravelTime
            Task { @MainActor [weak self] in
                guard let self, self.routeID == routeID else { return }
                self.route = nil
                self.routeID = nil
                self.routeDestination = nil
                let validTime = travelTime.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
                estimates[destination] = Estimate(travelTime: validTime, refreshAfter: .now.addingTimeInterval(Self.refreshInterval))
                publishAccess(validTime == nil ? .routeUnavailable : .available)
                onEstimatesChanged?()
            }
        }
    }

    private func mapItem(at location: CLLocation) -> MKMapItem {
        if #available(macOS 26.0, *) {
            return MKMapItem(location: location, address: nil)
        }
        return MKMapItem(placemark: MKPlacemark(coordinate: location.coordinate))
    }

    private func cancelRoute() {
        route?.cancel()
        route = nil
        routeDestination = nil
        routeID = nil
    }

    private func clearCandidates() {
        candidates.removeAll()
        estimates.removeAll()
        cancelRoute()
        if locationPending { manager?.stopUpdatingLocation() }
        locationPending = false
        locationRetryAfter = .distantPast
        origin = nil
    }

    private func isAuthorized(_ manager: CLLocationManager) -> Bool {
        manager.authorizationStatus == .authorizedAlways
    }

    private func updateAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedAlways:
            if access == .inactive || access == .permissionRequired || access == .denied { publishAccess(.available) }
        case .notDetermined:
            publishAccess(.permissionRequired)
        case .restricted, .denied:
            clearCandidates()
            publishAccess(.denied)
        @unknown default:
            clearCandidates()
            publishAccess(.denied)
        }
    }

    private func publishAccess(_ access: SystemCalendarLocationAccess) {
        guard self.access != access else { return }
        self.access = access
        onAccessChanged?(access)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard self.manager === manager else { return }
        updateAuthorization(manager)
        onEstimatesChanged?()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard self.manager === manager, locationPending else { return }
        locationPending = false
        origin = locations.last { $0.horizontalAccuracy >= 0 && abs($0.timestamp.timeIntervalSinceNow) < Self.refreshInterval }
        if origin == nil {
            locationRetryAfter = .now.addingTimeInterval(Self.refreshInterval)
            publishAccess(.locationUnavailable)
        } else {
            locationRetryAfter = .distantPast
            publishAccess(.available)
        }
        onEstimatesChanged?()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard self.manager === manager, locationPending else { return }
        locationPending = false
        origin = nil
        locationRetryAfter = .now.addingTimeInterval(Self.refreshInterval)
        publishAccess(isAuthorized(manager) ? .locationUnavailable : .denied)
        onEstimatesChanged?()
    }
}
