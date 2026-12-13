import Foundation

/// Versioned export/import document for the personalization models. Every
/// section is optional and decoded additively, so a document written by an
/// older build still restores whatever it contains and newer fields survive
/// round-tripping through `SearchPersonalizationDocumentIO`.
struct SearchPersonalizationDocument: Codable, Sendable {
    static let currentVersion = 1

    var version: Int
    var exportedAt: Date
    var decayModel: SearchAffinityDecayModel?
    var daypartTaste: SearchDaypartTaste?
    var querySelections: SearchQuerySelectionMap?
    var coSelection: SearchCoSelectionGraph?
    var genreProfile: SearchGenreTasteProfile?
    var explorationGovernor: SearchExplorationGovernor?

    init(
        version: Int = SearchPersonalizationDocument.currentVersion,
        exportedAt: Date = Date(),
        decayModel: SearchAffinityDecayModel? = nil,
        daypartTaste: SearchDaypartTaste? = nil,
        querySelections: SearchQuerySelectionMap? = nil,
        coSelection: SearchCoSelectionGraph? = nil,
        genreProfile: SearchGenreTasteProfile? = nil,
        explorationGovernor: SearchExplorationGovernor? = nil
    ) {
        self.version = version
        self.exportedAt = exportedAt
        self.decayModel = decayModel
        self.daypartTaste = daypartTaste
        self.querySelections = querySelections
        self.coSelection = coSelection
        self.genreProfile = genreProfile
        self.explorationGovernor = explorationGovernor
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case exportedAt
        case decayModel
        case daypartTaste
        case querySelections
        case coSelection
        case genreProfile
        case explorationGovernor
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            version: try container.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion,
            exportedAt: try container.decodeIfPresent(Date.self, forKey: .exportedAt) ?? .distantPast,
            decayModel: try container.decodeIfPresent(SearchAffinityDecayModel.self, forKey: .decayModel),
            daypartTaste: try container.decodeIfPresent(SearchDaypartTaste.self, forKey: .daypartTaste),
            querySelections: try container.decodeIfPresent(SearchQuerySelectionMap.self, forKey: .querySelections),
            coSelection: try container.decodeIfPresent(SearchCoSelectionGraph.self, forKey: .coSelection),
            genreProfile: try container.decodeIfPresent(SearchGenreTasteProfile.self, forKey: .genreProfile),
            explorationGovernor: try container.decodeIfPresent(SearchExplorationGovernor.self, forKey: .explorationGovernor)
        )
    }

    var isEmpty: Bool {
        decayModel == nil && daypartTaste == nil && querySelections == nil
            && coSelection == nil && genreProfile == nil && explorationGovernor == nil
    }

    /// Field-wise merge preferring the newer document's sections; either side
    /// supplies a section the other lacks.
    func merged(with newer: SearchPersonalizationDocument) -> SearchPersonalizationDocument {
        var result = newer
        if result.decayModel == nil { result.decayModel = decayModel }
        if result.daypartTaste == nil { result.daypartTaste = daypartTaste }
        if result.querySelections == nil { result.querySelections = querySelections }
        if result.coSelection == nil { result.coSelection = coSelection }
        if result.genreProfile == nil { result.genreProfile = genreProfile }
        if result.explorationGovernor == nil { result.explorationGovernor = explorationGovernor }
        result.version = Self.currentVersion
        result.exportedAt = max(exportedAt, newer.exportedAt)
        return result
    }
}

enum SearchPersonalizationDocumentIO {
    static func encode(_ document: SearchPersonalizationDocument) throws -> Data {
        try JSONEncoder().encode(document)
    }

    /// Returns nil for unreadable data or documents from a newer major schema.
    static func decode(_ data: Data) -> SearchPersonalizationDocument? {
        guard let document = try? JSONDecoder().decode(SearchPersonalizationDocument.self, from: data),
              document.version <= SearchPersonalizationDocument.currentVersion else { return nil }
        return document
    }
}
