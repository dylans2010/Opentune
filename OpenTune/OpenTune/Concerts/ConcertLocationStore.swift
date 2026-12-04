import CoreLocation
import Foundation
import MapKit
import Observation

/// The listener's location for concert proximity. A live fix is preferred, but
/// a manually entered city is always available so the artist page works
/// without granting location permission.
@MainActor
@Observable
final class ConcertLocationStore: NSObject, CLLocationManagerDelegate {
    static let shared = ConcertLocationStore()

    private let manager: CLLocationManager
    private let defaults = UserDefaults.standard
    private static let manualCityKey = "concerts.manualCity"
    private static let manualLatitudeKey = "concerts.manualLatitude"
    private static let manualLongitudeKey = "concerts.manualLongitude"

    private(set) var status: CLAuthorizationStatus
    private(set) var coordinate: ConcertCoordinate?
    private(set) var placeDescription: String?
    private(set) var isResolving = false
    private(set) var lastError: String?
    private(set) var didRequestAuthorization = false

    var hasLocation: Bool { coordinate != nil }

    var denied: Bool {
        status == .denied || status == .restricted
    }

    override init() {
        let manager = CLLocationManager()
        self.manager = manager
        status = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyReduced
        loadManualLocation()
    }

    /// Asks for location the first time the listener chooses "Use My Location".
    func requestAuthorization() {
        lastError = nil
        didRequestAuthorization = true
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            requestFix()
        default:
            break
        }
    }

    func requestFix() {
        lastError = nil
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            isResolving = true
            manager.requestLocation()
        case .notDetermined:
            didRequestAuthorization = true
            manager.requestWhenInUseAuthorization()
        default:
            break
        }
    }

    /// Geocodes a manually entered city and stores it so proximity sorting
    /// keeps working on later launches without another lookup.
    func setManualLocation(_ text: String) async -> Bool {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return false }
        isResolving = true
        lastError = nil
        defer { isResolving = false }
        do {
            let request = MKLocalSearch.Request(naturalLanguageQuery: query)
            let response = try await MKLocalSearch(request: request).start()
            guard let item = response.mapItems.first else {
                lastError = String(localized: "OpenTune couldn't find that place.")
                return false
            }
            let location = item.location
            let value = ConcertCoordinate(
                latitude: location.coordinate.latitude, longitude: location.coordinate.longitude
            )
            coordinate = value
            placeDescription = Self.description(for: item) ?? query
            defaults.set(query, forKey: Self.manualCityKey)
            defaults.set(value.latitude, forKey: Self.manualLatitudeKey)
            defaults.set(value.longitude, forKey: Self.manualLongitudeKey)
            return true
        } catch {
            lastError = String(localized: "OpenTune couldn't find that place.")
            return false
        }
    }

    func clearLocation() {
        coordinate = nil
        placeDescription = nil
        lastError = nil
        defaults.removeObject(forKey: Self.manualCityKey)
        defaults.removeObject(forKey: Self.manualLatitudeKey)
        defaults.removeObject(forKey: Self.manualLongitudeKey)
    }

    private func loadManualLocation() {
        guard defaults.object(forKey: Self.manualLatitudeKey) != nil,
              defaults.object(forKey: Self.manualLongitudeKey) != nil else { return }
        let latitude = defaults.double(forKey: Self.manualLatitudeKey)
        let longitude = defaults.double(forKey: Self.manualLongitudeKey)
        guard (-90...90).contains(latitude), (-180...180).contains(longitude) else { return }
        coordinate = ConcertCoordinate(latitude: latitude, longitude: longitude)
        placeDescription = defaults.string(forKey: Self.manualCityKey)
    }

    private static func description(for item: MKMapItem) -> String? {
        let representations = item.addressRepresentations
        let parts = [representations?.cityName, representations?.regionName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    // MARK: CLLocationManagerDelegate

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.status = status
            if status == .authorizedWhenInUse || status == .authorizedAlways, self.isResolving || self.didRequestAuthorization {
                self.requestFix()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        let latitude = last.coordinate.latitude
        let longitude = last.coordinate.longitude
        Task { @MainActor in
            self.coordinate = ConcertCoordinate(latitude: latitude, longitude: longitude)
            self.placeDescription = String(localized: "Current Location")
            self.isResolving = false
            self.lastError = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        Task { @MainActor in
            self.isResolving = false
            if self.coordinate == nil {
                self.lastError = String(localized: "OpenTune couldn't get your location. You can enter a city instead.")
            }
        }
    }

}
