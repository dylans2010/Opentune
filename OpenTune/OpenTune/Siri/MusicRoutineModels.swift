import AppIntents
import Foundation

struct ListenifyMusicRoutineConfiguration: Codable, Hashable, Sendable {
    var sourceRaw: String?
    var playlistID: String?
    var playlistName: String?
    var artist: String?
    var album: String?
    var genre: String?
    var moodRaw: String?
    var shuffleRaw: String?
    var djModeRaw: String?
    var audioSettingRaw: String?
    var transitionRaw: String?
    var downloadOffline: Bool
    var durationMinutes: Int?
    var recommendationKindRaw: String?
    var excludedArtists: [String]
    var requiresOffline: Bool

    init(
        sourceRaw: String? = nil,
        playlistID: String? = nil,
        playlistName: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        genre: String? = nil,
        moodRaw: String? = nil,
        shuffleRaw: String? = nil,
        djModeRaw: String? = nil,
        audioSettingRaw: String? = nil,
        transitionRaw: String? = nil,
        downloadOffline: Bool = false,
        durationMinutes: Int? = nil,
        recommendationKindRaw: String? = nil,
        excludedArtists: [String] = [],
        requiresOffline: Bool = false
    ) {
        self.sourceRaw = sourceRaw
        self.playlistID = playlistID
        self.playlistName = playlistName
        self.artist = artist
        self.album = album
        self.genre = genre
        self.moodRaw = moodRaw
        self.shuffleRaw = shuffleRaw
        self.djModeRaw = djModeRaw
        self.audioSettingRaw = audioSettingRaw
        self.transitionRaw = transitionRaw
        self.downloadOffline = downloadOffline
        self.durationMinutes = durationMinutes
        self.recommendationKindRaw = recommendationKindRaw
        self.excludedArtists = excludedArtists
        self.requiresOffline = requiresOffline
    }
}

struct ListenifyMusicRoutineRecord: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var configuration: ListenifyMusicRoutineConfiguration
    var createdAt: Date
    var updatedAt: Date
    var lastRunAt: Date?

    init(id: String = UUID().uuidString, name: String, configuration: ListenifyMusicRoutineConfiguration) {
        self.id = id
        self.name = name
        self.configuration = configuration
        createdAt = Date()
        updatedAt = createdAt
        lastRunAt = nil
    }
}

@MainActor
final class ListenifyMusicRoutineStore {
    static let shared = ListenifyMusicRoutineStore()

    private(set) var routines: [ListenifyMusicRoutineRecord] = []
    private var loaded = false

    private var fileURL: URL {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("OpenTune", isDirectory: true)
        return directory.appendingPathComponent("ListenifyMusicRoutines.json")
    }

    func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([ListenifyMusicRoutineRecord].self, from: data) else { return }
        routines = decoded
    }

    func all() -> [ListenifyMusicRoutineRecord] {
        loadIfNeeded()
        return routines.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func routine(_ id: String) -> ListenifyMusicRoutineRecord? {
        loadIfNeeded()
        return routines.first { $0.id == id }
    }

    func routine(named name: String) -> ListenifyMusicRoutineRecord? {
        loadIfNeeded()
        let needle = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return routines.first { $0.name.lowercased() == needle }
    }

    @discardableResult
    func create(name: String, configuration: ListenifyMusicRoutineConfiguration) throws -> ListenifyMusicRoutineRecord {
        loadIfNeeded()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SiriError.invalidRoutineName }
        guard routine(named: trimmed) == nil else { throw SiriError.appMessage(String(localized: "A music routine with that name already exists.")) }
        let record = ListenifyMusicRoutineRecord(name: trimmed, configuration: configuration)
        routines.append(record)
        try save()
        return record
    }

    @discardableResult
    func update(_ id: String, mutate: (inout ListenifyMusicRoutineRecord) -> Void) throws -> ListenifyMusicRoutineRecord {
        loadIfNeeded()
        guard let index = routines.firstIndex(where: { $0.id == id }) else { throw SiriError.routineMissing }
        mutate(&routines[index])
        routines[index].updatedAt = Date()
        try save()
        return routines[index]
    }

    func delete(_ id: String) throws {
        loadIfNeeded()
        guard let index = routines.firstIndex(where: { $0.id == id }) else { throw SiriError.routineMissing }
        routines.remove(at: index)
        try save()
    }

    private func save() throws {
        let url = fileURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(routines)
        try data.write(to: url, options: .atomic)
    }
}

@available(iOS 27.0, *)
struct ListenifyMusicRoutine: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Music Routine"
    static let defaultQuery = ListenifyMusicRoutineQuery()

    let id: String

    @Property(title: "Name")
    var name: String

    @Property(title: "Configuration Summary")
    var configurationSummary: String

    @Property(title: "Last Run")
    var lastRunAt: Date?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(configurationSummary)", image: .init(systemName: "calendar.badge.clock"))
    }

    init(_ record: ListenifyMusicRoutineRecord) {
        id = record.id
        name = record.name
        lastRunAt = record.lastRunAt
        var parts: [String] = []
        if let playlist = record.configuration.playlistName { parts.append(playlist) }
        if let source = record.configuration.sourceRaw { parts.append(source) }
        if let mood = record.configuration.moodRaw { parts.append(mood) }
        if record.configuration.downloadOffline { parts.append(String(localized: "offline")) }
        configurationSummary = parts.isEmpty ? String(localized: "Custom music routine") : parts.joined(separator: " • ")
    }
}

@available(iOS 27.0, *)
struct ListenifyMusicRoutineQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [ListenifyMusicRoutine] {
        let store = ListenifyMusicRoutineStore.shared
        return identifiers.compactMap { store.routine($0) }.map(ListenifyMusicRoutine.init)
    }

    @MainActor
    func entities(matching string: String) async throws -> [ListenifyMusicRoutine] {
        let store = ListenifyMusicRoutineStore.shared
        let needle = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return try await suggestedEntities() }
        return store.all()
            .filter { $0.name.lowercased().contains(needle) }
            .sorted { left, right in
                (left.name.lowercased() == needle ? 0 : 1, left.name) < (right.name.lowercased() == needle ? 0 : 1, right.name)
            }
            .map(ListenifyMusicRoutine.init)
    }

    @MainActor
    func suggestedEntities() async throws -> [ListenifyMusicRoutine] {
        ListenifyMusicRoutineStore.shared.all().prefix(50).map(ListenifyMusicRoutine.init)
    }
}
