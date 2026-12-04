import Foundation

/// A single upcoming concert date for an artist.
struct Concert: Codable, Hashable, Identifiable, Sendable {
    struct Venue: Codable, Hashable, Sendable {
        var name: String?
        var city: String?
        var region: String?
        var country: String?
        var latitude: Double?
        var longitude: Double?

        var displayName: String {
            let place = [city, region].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return place.isEmpty ? (country ?? "") : place.joined(separator: ", ")
        }

        var fullAddress: String {
            var parts: [String] = []
            if let name, !name.isEmpty { parts.append(name) }
            let place = [city, region, country].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !place.isEmpty { parts.append(place.joined(separator: ", ")) }
            return parts.joined(separator: " • ")
        }

        var coordinate: ConcertCoordinate? {
            guard let latitude, let longitude else { return nil }
            return ConcertCoordinate(latitude: latitude, longitude: longitude)
        }
    }

    var id: String
    var artistName: String
    var startDate: Date
    var venue: Venue
    var ticketURL: URL?
    var lineup: [String]

    var title: String {
        venue.name?.isEmpty == false ? venue.name! : artistName
    }

    var startDateText: String {
        Self.dayFormatter.string(from: startDate)
    }

    var startTimeText: String? {
        Self.timeFormatter.string(from: startDate)
    }

    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE, MMM d, yyyy"
        return formatter
    }()

    static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()
}

struct ConcertCoordinate: Hashable, Sendable {
    var latitude: Double
    var longitude: Double
}

/// How the concert list is ordered. Nearby is the default once a location is
/// known; without one it falls back to date so the list is never empty.
enum ConcertSort: String, CaseIterable, Identifiable {
    case nearby, date, location

    var id: String { rawValue }

    var title: String {
        switch self {
        case .nearby: return String(localized: "Nearby")
        case .date: return String(localized: "Date")
        case .location: return String(localized: "Location")
        }
    }
}

extension Concert {
    /// Straight-line distance from a coordinate, or nil when the venue has no
    /// coordinates or the listener has no location.
    func distance(from origin: ConcertCoordinate?) -> Double? {
        guard let origin, let venue = venue.coordinate else { return nil }
        let earthRadiusKm = 6_371.0
        let dLat = (venue.latitude - origin.latitude) * .pi / 180
        let dLon = (venue.longitude - origin.longitude) * .pi / 180
        let lat1 = origin.latitude * .pi / 180
        let lat2 = venue.latitude * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return earthRadiusKm * 2 * atan2(sqrt(a), sqrt(1 - a))
    }

    func matches(place query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return false }
        let haystack = [venue.name, venue.city, venue.region, venue.country].compactMap { $0 }.joined(separator: " ").lowercased()
        return haystack.contains(needle)
    }
}

enum ConcertFormatting {
    static func distance(_ kilometres: Double) -> String {
        let measurement = Measurement(value: kilometres, unit: UnitLength.kilometers)
        let formatter = MeasurementFormatter()
        formatter.unitOptions = .naturalScale
        formatter.numberFormatter.maximumFractionDigits = 0
        return formatter.string(from: measurement)
    }
}
