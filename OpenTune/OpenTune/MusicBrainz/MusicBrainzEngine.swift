import Foundation
import OpenTuneCore
import SwiftUI
#if canImport(EventKit)
import EventKit
#endif
#if canImport(UserNotifications)
import UserNotifications
#endif

struct MusicBrainzSearchService: Sendable {
    var client: MusicBrainzAPIClient

    private func searchWithFuzzyFallback<Payload: Codable & Sendable>(
        _ type: MusicBrainzEntityType,
        query: String,
        payload: Payload.Type,
        limit: Int
    ) async throws -> [Payload] {
        let exact = try await client.search(type, query: MusicBrainzNormalization.luceneQuoted(query), payload: payload, limit: limit).results
        guard exact.isEmpty, let fuzzyQuery = MusicBrainzNormalization.fuzzyLuceneQuery(query) else { return exact }
        return try await client.search(type, query: fuzzyQuery, payload: payload, limit: limit).results
    }

    func searchArtists(_ query: String, limit: Int = 10) async throws -> [MusicBrainzArtist] {
        try await searchWithFuzzyFallback(.artist, query: query, payload: MusicBrainzArtist.self, limit: limit)
    }

    func searchReleaseGroups(_ query: String, limit: Int = 10) async throws -> [MusicBrainzReleaseGroup] {
        try await searchWithFuzzyFallback(.releaseGroup, query: query, payload: MusicBrainzReleaseGroup.self, limit: limit)
    }

    func searchReleases(_ query: String, limit: Int = 10) async throws -> [MusicBrainzRelease] {
        try await searchWithFuzzyFallback(.release, query: query, payload: MusicBrainzRelease.self, limit: limit)
    }

    func searchRecordings(_ query: String, limit: Int = 10) async throws -> [MusicBrainzRecording] {
        try await searchWithFuzzyFallback(.recording, query: query, payload: MusicBrainzRecording.self, limit: limit)
    }

    func searchWorks(_ query: String, limit: Int = 10) async throws -> [MusicBrainzWork] {
        try await searchWithFuzzyFallback(.work, query: query, payload: MusicBrainzWork.self, limit: limit)
    }

    func searchLabels(_ query: String, limit: Int = 10) async throws -> [MusicBrainzLabel] {
        try await searchWithFuzzyFallback(.label, query: query, payload: MusicBrainzLabel.self, limit: limit)
    }

    func searchAreas(_ query: String, limit: Int = 10) async throws -> [MusicBrainzAreaDetail] {
        try await searchWithFuzzyFallback(.area, query: query, payload: MusicBrainzAreaDetail.self, limit: limit)
    }

    func searchPlaces(_ query: String, limit: Int = 10) async throws -> [MusicBrainzPlace] {
        try await searchWithFuzzyFallback(.place, query: query, payload: MusicBrainzPlace.self, limit: limit)
    }

    func searchEvents(_ query: String, limit: Int = 10) async throws -> [MusicBrainzEvent] {
        try await searchWithFuzzyFallback(.event, query: query, payload: MusicBrainzEvent.self, limit: limit)
    }

    func searchInstruments(_ query: String, limit: Int = 10) async throws -> [MusicBrainzInstrument] {
        try await searchWithFuzzyFallback(.instrument, query: query, payload: MusicBrainzInstrument.self, limit: limit)
    }


    func searchSeries(_ query: String, limit: Int = 10) async throws -> [MusicBrainzSeries] {
        try await searchWithFuzzyFallback(.series, query: query, payload: MusicBrainzSeries.self, limit: limit)
    }

    func searchTags(_ query: String, limit: Int = 10) async throws -> [MusicBrainzTagDetail] {
        try await searchWithFuzzyFallback(.tag, query: query, payload: MusicBrainzTagDetail.self, limit: limit)
    }

    func searchURLs(_ query: String, limit: Int = 10) async throws -> [MusicBrainzURLEntity] {
        try await searchWithFuzzyFallback(.url, query: query, payload: MusicBrainzURLEntity.self, limit: limit)
    }

    func lookupMBID(_ mbid: String, type: MusicBrainzEntityType) async -> MusicBrainzEntityMatch? {
        do {
            switch type {
            case .artist:
                let entity = try await client.lookupArtist(mbid, priority: .userInitiated)
                return MusicBrainzEntityMatch(id: "artist:\(entity.id)", entityType: .artist, title: entity.name, subtitle: [entity.type, entity.disambiguation, entity.country].compactMap { $0 }.joined(separator: " · "), mbid: entity.id, score: 100, artworkURL: nil, payload: nil)
            case .releaseGroup:
                let entity = try await client.lookupReleaseGroup(mbid, priority: .userInitiated)
                return MusicBrainzEntityMatch(id: "release-group:\(entity.id)", entityType: .releaseGroup, title: entity.title, subtitle: [entity.artistNames, entity.classification, entity.firstReleaseDate?.displayText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "), mbid: entity.id, score: 100, artworkURL: nil, payload: nil)
            case .release:
                let entity = try await client.lookupRelease(mbid, priority: .userInitiated)
                return MusicBrainzEntityMatch(id: "release:\(entity.id)", entityType: .release, title: entity.title, subtitle: [entity.artistNames, entity.date?.displayText, entity.country].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "), mbid: entity.id, score: 100, artworkURL: nil, payload: nil)
            case .recording:
                let entity = try await client.lookupRecording(mbid, priority: .userInitiated)
                return MusicBrainzEntityMatch(id: "recording:\(entity.id)", entityType: .recording, title: entity.title, subtitle: entity.artistNames, mbid: entity.id, score: 100, artworkURL: nil, payload: nil)
            case .work:
                let entity = try await client.lookupWork(mbid, priority: .userInitiated)
                return MusicBrainzEntityMatch(id: "work:\(entity.id)", entityType: .work, title: entity.title, subtitle: [entity.type, entity.language].compactMap { $0 }.joined(separator: " · "), mbid: entity.id, score: 100, artworkURL: nil, payload: nil)
            case .label:
                let entity = try await client.lookupLabel(mbid, priority: .userInitiated)
                return MusicBrainzEntityMatch(id: "label:\(entity.id)", entityType: .label, title: entity.name, subtitle: [entity.type, entity.area?.name, entity.disambiguation].compactMap { $0 }.joined(separator: " · "), mbid: entity.id, score: 100, artworkURL: nil, payload: nil)
            case .area:
                let entity = try await client.lookupArea(mbid, priority: .userInitiated)
                return MusicBrainzEntityMatch(id: "area:\(entity.id)", entityType: .area, title: entity.name, subtitle: entity.type ?? "", mbid: entity.id, score: 100, artworkURL: nil, payload: nil)
            case .place:
                let entity = try await client.lookupPlace(mbid, priority: .userInitiated)
                return MusicBrainzEntityMatch(id: "place:\(entity.id)", entityType: .place, title: entity.name, subtitle: [entity.type, entity.area?.name].compactMap { $0 }.joined(separator: " · "), mbid: entity.id, score: 100, artworkURL: nil, payload: nil)
            case .event:
                let entity = try await client.lookupEvent(mbid, priority: .userInitiated)
                return MusicBrainzEntityMatch(id: "event:\(entity.id)", entityType: .event, title: entity.name, subtitle: entity.type ?? "", mbid: entity.id, score: 100, artworkURL: nil, payload: nil)
            case .instrument:
                let entity = try await client.lookupInstrument(mbid, priority: .userInitiated)
                return MusicBrainzEntityMatch(id: "instrument:\(entity.id)", entityType: .instrument, title: entity.name, subtitle: entity.type ?? "", mbid: entity.id, score: 100, artworkURL: nil, payload: nil)
            case .series:
                let entity = try await client.lookupSeries(mbid, priority: .userInitiated)
                return MusicBrainzEntityMatch(id: "series:\(entity.id)", entityType: .series, title: entity.name, subtitle: entity.type ?? "", mbid: entity.id, score: 100, artworkURL: nil, payload: nil)
            case .url:
                let entity = try await client.lookupURL(mbid, priority: .userInitiated)
                return MusicBrainzEntityMatch(id: entity.id, entityType: .url, title: entity.resource ?? entity.id, subtitle: "Music metadata URL relationship", mbid: entity.id, score: 100, artworkURL: nil, payload: nil)
            case .tag:
                return nil
            }
        } catch {
            return nil
        }
    }

    func combined(_ query: String, type: MusicBrainzEntityType? = nil) async -> [MusicBrainzEntityMatch] {
        guard FeatureFlags.isEnabled(FeatureFlags.musicExtraIntents) else { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return [] }

        var matches: [MusicBrainzEntityMatch] = []
        if trimmed.range(of: #"^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$"#, options: .regularExpression) != nil {
            if let type, let match = await lookupMBID(trimmed, type: type) {
                matches.append(match)
            } else if type == nil {
                for candidateType in [MusicBrainzEntityType.artist, .releaseGroup, .recording, .release, .work, .label] {
                    if Task.isCancelled { return [] }
                    if let match = await lookupMBID(trimmed, type: candidateType) {
                        matches.append(match)
                        break
                    }
                }
            }
            if !matches.isEmpty { return matches }
        }
        let compactIdentifier = trimmed.replacingOccurrences(of: "-", with: "").uppercased()
        if trimmed.range(of: #"^[A-Z]{2}[A-Z0-9]{3}\d{7}$"#, options: .regularExpression) != nil,
           type == nil || type == .recording,
           let recordings = try? await client.search(.recording, query: "isrc:\(MusicBrainzNormalization.luceneQuoted(trimmed))", payload: MusicBrainzRecording.self, limit: 5).results {
            matches += recordings.map {
                MusicBrainzEntityMatch(id: "recording:\($0.id)", entityType: .recording, title: $0.title, subtitle: ["ISRC " + trimmed, $0.artistNames].joined(separator: " · "), mbid: $0.id, score: 100, artworkURL: nil, payload: nil)
            }
        }
        let compactISWC = trimmed.uppercased().replacingOccurrences(of: #"[^A-Z0-9]"#, with: "", options: .regularExpression)
        if compactISWC.range(of: #"^T\d{10}$"#, options: .regularExpression) != nil,
           type == nil || type == .work,
           let works = try? await client.search(.work, query: "iswc:\(compactISWC)", payload: MusicBrainzWork.self, limit: 5).results {
            matches += works.map {
                MusicBrainzEntityMatch(id: "work:\($0.id)", entityType: .work, title: $0.title, subtitle: "ISWC " + compactISWC, mbid: $0.id, score: 100, artworkURL: nil, payload: nil)
            }
        }
        if compactIdentifier.range(of: #"^\d{8,14}$"#, options: .regularExpression) != nil,
           type == nil || type == .release,
           let releases = try? await client.search(.release, query: "barcode:\(compactIdentifier)", payload: MusicBrainzRelease.self, limit: 5).results {
            matches += releases.map {
                MusicBrainzEntityMatch(id: "release:\($0.id)", entityType: .release, title: $0.title, subtitle: ["Barcode " + compactIdentifier, $0.artistNames].joined(separator: " · "), mbid: $0.id, score: 100, artworkURL: nil, payload: nil)
            }
        }
        if type == nil || type == .artist,
           let artists = try? await searchArtists(trimmed) {
            matches += artists.map {
                MusicBrainzEntityMatch(id: "artist:\($0.id)", entityType: .artist, title: $0.name, subtitle: [$0.type, $0.disambiguation, $0.country].compactMap { $0 }.joined(separator: " · "), mbid: $0.id, score: $0.score, artworkURL: nil, payload: nil)
            }
        }
        if type == nil || type == .releaseGroup,
           let groups = try? await searchReleaseGroups(trimmed) {
            matches += groups.map {
                MusicBrainzEntityMatch(id: "release-group:\($0.id)", entityType: .releaseGroup, title: $0.title, subtitle: [$0.artistNames, $0.classification, $0.firstReleaseDate?.displayText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "), mbid: $0.id, score: $0.score, artworkURL: nil, payload: nil)
            }
        }
        if type == nil || type == .recording,
           let recordings = try? await searchRecordings(trimmed) {
            matches += recordings.map {
                MusicBrainzEntityMatch(id: "recording:\($0.id)", entityType: .recording, title: $0.title, subtitle: [$0.artistNames, $0.firstReleaseDate?.displayText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "), mbid: $0.id, score: $0.score, artworkURL: nil, payload: nil)
            }
        }
        if type == nil || type == .release,
           let releases = try? await searchReleases(trimmed) {
            matches += releases.map {
                MusicBrainzEntityMatch(id: "release:\($0.id)", entityType: .release, title: $0.title, subtitle: [$0.artistNames, $0.date?.displayText, $0.country].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "), mbid: $0.id, score: $0.score, artworkURL: nil, payload: nil)
            }
        }
        if type == nil || type == .label,
           let labels = try? await searchLabels(trimmed) {
            matches += labels.map {
                MusicBrainzEntityMatch(id: "label:\($0.id)", entityType: .label, title: $0.name, subtitle: [$0.type, $0.area?.name, $0.disambiguation].compactMap { $0 }.joined(separator: " · "), mbid: $0.id, score: $0.score, artworkURL: nil, payload: nil)
            }
        }
        if type == nil || type == .work,
           let works = try? await searchWorks(trimmed) {
            matches += works.map {
                MusicBrainzEntityMatch(id: "work:\($0.id)", entityType: .work, title: $0.title, subtitle: [$0.type, $0.language].compactMap { $0 }.joined(separator: " · "), mbid: $0.id, score: $0.score, artworkURL: nil, payload: nil)
            }
        }
        if type == .area,
           let areas = try? await searchAreas(trimmed) {
            matches += areas.map {
                MusicBrainzEntityMatch(id: "area:\($0.id)", entityType: .area, title: $0.name, subtitle: $0.type ?? "", mbid: $0.id, score: $0.score, artworkURL: nil, payload: nil)
            }
        }
        if type == .place,
           let places = try? await searchPlaces(trimmed) {
            matches += places.map {
                MusicBrainzEntityMatch(id: "place:\($0.id)", entityType: .place, title: $0.name, subtitle: [$0.type, $0.area?.name].compactMap { $0 }.joined(separator: " · "), mbid: $0.id, score: $0.score, artworkURL: nil, payload: nil)
            }
        }
        if type == .event,
           let events = try? await searchEvents(trimmed) {
            matches += events.map {
                MusicBrainzEntityMatch(id: "event:\($0.id)", entityType: .event, title: $0.name, subtitle: [$0.type, $0.lifeSpan?.begin?.displayText].compactMap { $0 }.joined(separator: " · "), mbid: $0.id, score: $0.score, artworkURL: nil, payload: nil)
            }
        }
        if type == .instrument,
           let instruments = try? await searchInstruments(trimmed) {
            matches += instruments.map {
                MusicBrainzEntityMatch(id: "instrument:\($0.id)", entityType: .instrument, title: $0.name, subtitle: [$0.type, $0.description].compactMap { $0 }.joined(separator: " · "), mbid: $0.id, score: $0.score, artworkURL: nil, payload: nil)
            }
        }

        if type == .series,
           let series = try? await searchSeries(trimmed) {
            matches += series.map {
                MusicBrainzEntityMatch(id: "series:\($0.id)", entityType: .series, title: $0.name, subtitle: [$0.type, $0.disambiguation].compactMap { $0 }.joined(separator: " · "), mbid: $0.id, score: $0.score, artworkURL: nil, payload: nil)
            }
        }
        if type == .tag,
           let tags = try? await searchTags(trimmed) {
            matches += tags.enumerated().map { index, tag in
                MusicBrainzEntityMatch(id: "tag:\(tag.name)", entityType: .tag, title: tag.name, subtitle: "Music metadata tag", mbid: tag.name, score: tag.score ?? max(0, 90 - index), artworkURL: nil, payload: nil)
            }
        }

        if type == .url,
           let urls = try? await searchURLs(trimmed) {
            matches += urls.enumerated().map { index, entity in
                MusicBrainzEntityMatch(id: entity.id, entityType: .url, title: entity.resource ?? entity.id, subtitle: "Music metadata URL relationship", mbid: entity.id, score: entity.score ?? max(0, 90 - index), artworkURL: nil, payload: nil)
            }
        }

        var seen = Set<String>()
        let normalizedQuery = MusicBrainzNormalization.normalized(trimmed)
        return matches.filter { seen.insert($0.id).inserted }
            .sorted {
                let leftExact = MusicBrainzNormalization.normalized($0.title) == normalizedQuery
                let rightExact = MusicBrainzNormalization.normalized($1.title) == normalizedQuery
                if leftExact != rightExact { return leftExact }
                return ($0.score ?? 0) > ($1.score ?? 0)
            }
    }
}

struct MusicBrainzEngine: Sendable {
    let cache: MusicBrainzCache
    let store: MusicBrainzStore
    let client: MusicBrainzAPIClient
    let catalog: MusicBrainzCatalogService
    let resolver: MusicBrainzEntityResolver
    let releases: MusicBrainzReleaseService
    let artwork: MusicBrainzArtworkService
    let search: MusicBrainzSearchService
    let enrichment: MusicBrainzMetadataEnrichmentService
    let history: MusicBrainzHistoryService
    let djContext: MusicBrainzDJContextProvider

    init() {
        let cache = MusicBrainzCache()
        let store = MusicBrainzStore()
        let client = MusicBrainzAPIClient(cache: cache)
        let catalog = MusicBrainzCatalogService(client: client)
        let resolver = MusicBrainzEntityResolver(client: client, store: store)
        self.cache = cache
        self.store = store
        self.client = client
        self.catalog = catalog
        self.resolver = resolver
        self.releases = MusicBrainzReleaseService(client: client, catalog: catalog, resolver: resolver, store: store)
        self.artwork = MusicBrainzArtworkService(client: client)
        self.search = MusicBrainzSearchService(client: client)
        self.enrichment = MusicBrainzMetadataEnrichmentService(resolver: resolver, catalog: catalog, store: store)
        self.history = MusicBrainzHistoryService(catalog: catalog)
        self.djContext = MusicBrainzDJContextProvider(store: store)
    }
}

@MainActor
final class MusicBrainzRuntime: ObservableObject {
    static let shared = MusicBrainzRuntime()

    @Published private(set) var isEnabled = false
    private var engineInstance: MusicBrainzEngine?
    private var observer: NSObjectProtocol?
    private var started = false

    private init() {}

    var engine: MusicBrainzEngine? {
        reconcile()
        return engineInstance
    }

    func start() {
        guard !started else { return }
        started = true
        observer = NotificationCenter.default.addObserver(forName: .featureFlagsDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.reconcile()
            }
        }
        reconcile()
    }

    func reconcile() {
        let enabled = FeatureFlags.isEnabled(FeatureFlags.musicExtraIntents)
        if isEnabled != enabled { isEnabled = enabled }
        if enabled {
            if engineInstance == nil {
                let engine = MusicBrainzEngine()
                GlobalCacheManager.shared.register(engine.cache)
                engineInstance = engine
            }
        } else {
            if let oldEngine = engineInstance {
                Task(priority: .utility) {
                    await MusicBrainzRequestScheduler.shared.cancelAll()
                    await MusicBrainzNotificationService.shared.cancelAllReleaseReminders()
                    await oldEngine.store.removeAllMusicBrainzContent()
                }
            }
            engineInstance = nil
        }
    }
}

actor MusicBrainzNotificationService {
    static let shared = MusicBrainzNotificationService()

    private let prefix = "musicbrainz.release."

    func scheduleReminder(for release: SavedMusicBrainzRelease) async -> String? {
        #if canImport(UserNotifications)
        guard FeatureFlags.isEnabled(FeatureFlags.musicExtraIntents),
              release.reminderEnabled,
              release.releaseDate.precision == .day,
              let releaseDay = release.releaseDate.date else { return nil }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        let authorized: Bool
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            authorized = true
        case .notDetermined:
            authorized = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) == true
        default:
            authorized = false
        }
        guard authorized else { return nil }

        var components = Calendar.current.dateComponents([.year, .month, .day], from: releaseDay)
        components.hour = 9
        components.minute = 0
        guard let reminderDate = Calendar.current.date(from: components), reminderDate > Date() else { return nil }
        let identifier = prefix + release.id
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Release day: \(release.title)")
        content.body = String(localized: "\(release.artistName) has a release dated today. Open Listenify to check availability.")
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminderDate), repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        try? await center.add(request)
        return identifier
        #else
        return nil
        #endif
    }

    func cancelReminder(id: String?) async {
        #if canImport(UserNotifications)
        guard let id else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
        #endif
    }

    func cancelAllReleaseReminders() async {
        #if canImport(UserNotifications)
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let ids = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
        #endif
    }
}

actor MusicBrainzReleaseCalendarService {
    static let shared = MusicBrainzReleaseCalendarService()

    func addToCalendar(_ release: SavedMusicBrainzRelease) async throws {
        guard FeatureFlags.isEnabled(FeatureFlags.musicExtraIntents),
              release.releaseDate.precision == .day,
              let releaseDay = release.releaseDate.date else {
            throw MusicBrainzAPIError.invalidResponse
        }
        #if canImport(EventKit)
        let store = EKEventStore()
        let authorized: Bool
        if #available(iOS 17.0, *) {
            authorized = try await store.requestWriteOnlyAccessToEvents()
        } else {
            authorized = try await store.requestAccess(to: .event)
        }
        guard authorized else { throw MusicBrainzAPIError.unauthorized }
        let calendar = store.defaultCalendarForNewEvents
        guard let calendar else { throw MusicBrainzAPIError.invalidResponse }
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = String(localized: "Release day: \(release.title)")
        event.notes = "\(release.artistName)\nCatalog release group: \(release.releaseGroupID)\nPlayback availability is not guaranteed by metadata catalogs."
        event.startDate = releaseDay
        event.endDate = Calendar.current.date(byAdding: .day, value: 1, to: releaseDay) ?? releaseDay
        event.isAllDay = true
        try store.save(event, span: .thisEvent)
        #endif
    }
}
