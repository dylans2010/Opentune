import EventKit
import Foundation

enum ConcertCalendarError: Error, Equatable {
    case accessDenied
    case noCalendar
    case saveFailed

    var userMessage: String {
        switch self {
        case .accessDenied:
            return String(localized: "OpenTune needs calendar access to add this concert. You can allow it in Settings.")
        case .noCalendar:
            return String(localized: "OpenTune couldn't find a calendar to save the concert in.")
        case .saveFailed:
            return String(localized: "OpenTune couldn't add the concert to your calendar.")
        }
    }
}

/// Adds a concert to the user's calendar with write-only access, so OpenTune
/// never reads existing events.
enum ConcertCalendar {
    static func add(_ concert: Concert) async throws {
        let store = EKEventStore()
        let granted: Bool
        do {
            granted = try await store.requestWriteOnlyAccessToEvents()
        } catch {
            throw ConcertCalendarError.accessDenied
        }
        guard granted else { throw ConcertCalendarError.accessDenied }
        guard let calendar = store.defaultCalendarForNewEvents else { throw ConcertCalendarError.noCalendar }

        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = concert.venue.name?.isEmpty == false
            ? "\(concert.artistName) — \(concert.venue.name!)"
            : concert.artistName
        event.startDate = concert.startDate
        event.endDate = concert.startDate.addingTimeInterval(2 * 60 * 60)
        event.isAllDay = false

        let address = concert.venue.fullAddress
        if !address.isEmpty { event.location = address }
        if let ticketURL = concert.ticketURL {
            event.url = ticketURL
            event.notes = String(localized: "Tickets: \(ticketURL.absoluteString)\nTimes are venue local time.")
        } else {
            event.notes = String(localized: "Times are venue local time.")
        }

        do {
            try store.save(event, span: .thisEvent, commit: true)
        } catch {
            throw ConcertCalendarError.saveFailed
        }
    }
}
