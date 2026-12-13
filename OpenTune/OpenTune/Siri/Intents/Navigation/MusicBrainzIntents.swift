import AppIntents
import Foundation
import OpenTuneCore

@available(iOS 27.3, *)
enum ListenifyMusicMetadataAction: String, AppEnum {
    case artistDiscography
    case artistInformation
    case songCredits
    case producerCatalog
    case songwriterCatalog
    case composerCatalog
    case alternativeVersions
    case albumEditions
    case recordLabel
    case releaseAnniversaries
    case artistCollaborations
    case genreMusic
    case releaseDate
    case saveRelease
    case savedReleases
    case releasesOnThisDay

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Music Metadata Action"
    static let caseDisplayRepresentations: [ListenifyMusicMetadataAction: DisplayRepresentation] = [
        .artistDiscography: DisplayRepresentation(title: "Artist Discography", synonyms: ["discography", "albums by artist"]),
        .artistInformation: DisplayRepresentation(title: "Artist Information", synonyms: ["artist details", "artist relationships"]),
        .songCredits: DisplayRepresentation(title: "Song Credits", synonyms: ["who produced", "who wrote", "credits"]),
        .producerCatalog: DisplayRepresentation(title: "Producer Catalog", synonyms: ["other songs by this producer", "production credits"]),
        .songwriterCatalog: DisplayRepresentation(title: "Songwriter Catalog", synonyms: ["other songs by this songwriter", "writing credits"]),
        .composerCatalog: DisplayRepresentation(title: "Composer Catalog", synonyms: ["other music by this composer", "composition credits"]),
        .alternativeVersions: DisplayRepresentation(title: "Other Versions", synonyms: ["covers", "alternate recordings", "versions"]),
        .albumEditions: DisplayRepresentation(title: "Album Editions", synonyms: ["other versions of album", "compare editions"]),
        .recordLabel: DisplayRepresentation(title: "Record Label", synonyms: ["label", "label catalog"]),
        .releaseAnniversaries: DisplayRepresentation(title: "Release Anniversaries", synonyms: ["released on this day", "music history"]),
        .artistCollaborations: DisplayRepresentation(title: "Artist Collaborations", synonyms: ["collaborations", "collaborators"]),
        .genreMusic: DisplayRepresentation(title: "Genre Exploration", synonyms: ["genre", "discover genre"]),
        .releaseDate: DisplayRepresentation(title: "Release Date", synonyms: ["when is album coming out", "album countdown"]),
        .saveRelease: DisplayRepresentation(title: "Save Upcoming Release", synonyms: ["notify me", "follow album", "save release"]),
        .savedReleases: DisplayRepresentation(title: "Saved Upcoming Releases", synonyms: ["my saved releases", "release alerts"]),
        .releasesOnThisDay: DisplayRepresentation(title: "Released on This Day", synonyms: ["albums released on this day", "release anniversaries"]),
    ]
}

@available(iOS 27.3, *)
struct ShowMusicBrainzUpcomingReleasesIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Show Upcoming Releases in Listenify"
    static let description: IntentDescription? = IntentDescription(
        "Opens Listenify's MusicBrainz-powered upcoming releases page, including releases from frequently played and saved artists when cataloged.",
        categoryName: "Navigation",
        searchKeywords: ["upcoming albums", "new releases", "album countdown", "release calendar"]
    )
    static let supportedModes: IntentModes = .foreground

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = try await siri.run(Self.catalog.id) { try $0.openMusicBrainzUpcomingReleases() }
        return .result(dialog: "\(message)")
    }

    static let catalog = SiriActionDescriptor(
        ShowMusicBrainzUpcomingReleasesIntent.self, .navigation, "calendar",
        examples: [
            "Show upcoming albums from my favorite artists in Listenify",
            "Show my saved upcoming releases in Listenify",
            "Open my release calendar in Listenify",
        ],
        foreground: true,
        keywords: ["upcoming", "releases", "album countdown", "release calendar", "musicbrainz"]
    )
}

@available(iOS 27.3, *)
struct ShowMusicBrainzMetadataIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Show Music Metadata in Listenify"
    static let description: IntentDescription? = IntentDescription(
        "Resolves a real MusicBrainz entity and opens the matching metadata destination: an artist discography or relationships, song credits, other versions, album editions, a record label, release history, collaborations, or genre exploration.",
        categoryName: "Navigation",
        searchKeywords: ["music credits", "producer", "songwriter", "discography", "album editions", "record label", "covers", "music history"]
    )
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Action", description: "The metadata experience to open.")
    var action: ListenifyMusicMetadataAction

    @Parameter(title: "Music Entity", description: "A MusicBrainz artist, recording, release, work, label, or other cataloged entity.")
    var entity: ListenifyMusicBrainzEntity?

    @Parameter(title: "Name", description: "The artist, song, album, label, or genre to look up. The current song or artist is used when empty.")
    var query: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Show \(\.$action) in Listenify") {
            \.$entity
            \.$query
        }
    }

    @Dependency private var siri: SiriManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = try await siri.run(Self.catalog.id) { try await $0.openMusicBrainzMetadata(action: action, entity: entity, query: query) }
        return .result(dialog: "\(message)")
    }

    static let catalog = SiriActionDescriptor(
        ShowMusicBrainzMetadataIntent.self, .search, "music.note.list",
        examples: [
            "Show me this artist's discography in Listenify",
            "Who produced this song in Listenify?",
            "Find other songs by this producer in Listenify",
            "Show other versions of this album in Listenify",
            "Find covers of this song in Listenify",
            "Find music from this record label in Listenify",
            "Show collaborations involving this artist in Listenify",
            "Discover music from this genre in Listenify",
            "When is this album coming out in Listenify?",
            "Notify me when this album releases in Listenify",
            "Show my saved upcoming releases in Listenify",
            "Show albums released on this day in Listenify",
        ],
        parameters: [
            .required("Action", "Discography, credits, versions, editions, label, history, collaborations, or genre exploration."),
            .optional("Music Entity", "A cataloged MusicBrainz entity when the system supplies one."),
            .optional("Name", "The artist, song, album, label, or genre. Defaults to the current track."),
        ],
        foreground: true,
        keywords: ["musicbrainz", "metadata", "credits", "producer", "songwriter", "composer", "discography", "covers", "record label", "editions", "collaborations"]
    )
}

@available(iOS 27.3, *)
extension SiriActionRegistry {
    static let musicBrainzIntents: [any SiriCataloguedIntent.Type] = [
        ShowMusicBrainzUpcomingReleasesIntent.self,
        ShowMusicBrainzMetadataIntent.self,
    ]
}
