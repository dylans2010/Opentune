import AppIntents
import Foundation
import OpenTuneCore

@available(iOS 27.3, *)
struct ListenifyMusicBrainzEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Music Metadata Entity"
    static let defaultQuery = ListenifyMusicBrainzEntityQuery()

    let id: String

    @Property(title: "Name")
    var title: String

    @Property(title: "Entity Type")
    var entityType: String

    @Property(title: "MusicBrainz Identifier")
    var mbid: String

    @Property(title: "Description")
    var subtitle: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(subtitle.isEmpty ? entityType : subtitle)", image: .init(systemName: "music.note.list"))
    }

    init(match: MusicBrainzEntityMatch) {
        id = match.id
        title = match.title
        entityType = match.entityType.rawValue
        mbid = match.mbid ?? match.id
        subtitle = match.subtitle
    }
}

@available(iOS 27.3, *)
actor ListenifyMusicBrainzEntityRegistry {
    static let shared = ListenifyMusicBrainzEntityRegistry()
    private var entities: [String: ListenifyMusicBrainzEntity] = [:]
    private var order: [String] = []

    func store(_ entities: [ListenifyMusicBrainzEntity]) {
        for entity in entities {
            self.entities[entity.id] = entity
            order.removeAll { $0 == entity.id }
            order.append(entity.id)
        }
        while order.count > 200 {
            self.entities.removeValue(forKey: order.removeFirst())
        }
    }

    func entities(for identifiers: [String]) -> [ListenifyMusicBrainzEntity] {
        identifiers.compactMap { entities[$0] }
    }
}

@available(iOS 27.3, *)
struct ListenifyMusicBrainzEntityQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [ListenifyMusicBrainzEntity] {
        await ListenifyMusicBrainzEntityRegistry.shared.entities(for: identifiers)
    }

    func entities(matching string: String) async throws -> [ListenifyMusicBrainzEntity] {
        let query = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else { return [] }
        let engine = await MainActor.run { MusicBrainzRuntime.shared.engine }
        guard let engine else { return [] }
        let matches = await engine.search.combined(query)
        let entities = matches.prefix(25).map(ListenifyMusicBrainzEntity.init(match:))
        await ListenifyMusicBrainzEntityRegistry.shared.store(entities)
        return entities
    }

    func suggestedEntities() async throws -> [ListenifyMusicBrainzEntity] {
        []
    }
}
