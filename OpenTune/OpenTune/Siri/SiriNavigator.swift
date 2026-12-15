import Foundation
import Observation
import SwiftUI

/// Carries a navigation request from an App Intent to the SwiftUI hierarchy. The request stays
/// pending until a `RoutedStack` consumes it, so it also works when Siri cold-launches the app.
@MainActor
@Observable
final class SiriNavigator {
    static let shared = SiriNavigator()

    enum Destination {
        case route(Route)
        case settings(SettingsDestination)
        case library(LibraryDestination)
        case statistics(StatisticsDestination)
        case intelligence(IntelligenceDestination)
        case social(SocialDestination)
        case browse(SearchBrowseDestination)
        case musicBrainz(MusicBrainzDestination)

        func append(to path: inout NavigationPath) {
            switch self {
            case let .route(value): path.append(value)
            case let .settings(value): path.append(value)
            case let .library(value): path.append(value)
            case let .statistics(value): path.append(value)
            case let .intelligence(value): path.append(value)
            case let .social(value): path.append(value)
            case let .browse(value): path.append(value)
            case let .musicBrainz(value): path.append(value)
            }
        }
    }

    enum Sheet: String, Identifiable {
        case dj, stn
        var id: String { rawValue }
    }

    struct Request: Identifiable {
        let id = UUID()
        var tab: AppTab
        var destinations: [Destination]
    }

    /// The tab to select. `RootView` reads this; the matching `RoutedStack` consumes the request.
    private(set) var pending: Request?
    var sheet: Sheet?

    private init() {}

    func open(tab: AppTab, _ destinations: [Destination]) {
        sheet = nil
        pending = Request(tab: tab, destinations: destinations)
    }

    func present(_ sheet: Sheet) {
        self.sheet = sheet
    }

    /// Replaces the stack's path with the requested destinations (an empty list pops to the root).
    func consume(for tab: AppTab, into path: inout NavigationPath) {
        guard let request = pending, request.tab == tab else { return }
        pending = nil
        var fresh = NavigationPath()
        for destination in request.destinations { destination.append(to: &fresh) }
        path = fresh
    }
}
