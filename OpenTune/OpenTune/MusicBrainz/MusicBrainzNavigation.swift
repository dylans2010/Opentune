import SwiftUI


extension MusicBrainzEntityMatch {
    var destination: MusicBrainzDestination? {
        let id = mbid ?? self.id
        switch entityType {
        case .artist: return .artistInformation(artistID: id, name: title)
        case .recording: return .recording(id: id, title: title)
        case .releaseGroup: return .releaseGroup(id: id, title: title)
        case .release: return .albumEditionDetail(releaseID: id, title: title)
        case .work: return .musicalWork(id: id, title: title)
        case .label: return .label(id: id, name: title)
        case .area, .place, .event, .instrument, .series: return .entity(type: entityType, id: id, title: title)
        case .tag: return .genreExplorer(name: title)
        case .url: return .entity(type: .url, id: id, title: title)
        }
    }
}

enum MusicBrainzDestination: Hashable {
    case explorer
    case genreExplorer(name: String)
    case upcomingReleases
    case upcomingReleaseDetail(releaseGroupID: String, title: String)
    case releaseCalendar
    case savedReleases
    case albumCountdown(releaseGroupID: String, title: String)
    case artistInformation(artistID: String, name: String)
    case artistInformationByName(name: String)
    case artistDiscography(artistID: String, name: String)
    case artistDiscographyByName(name: String)
    case artistTimeline(artistID: String, name: String)
    case releaseGroup(id: String, title: String)
    case albumEditions(releaseGroupID: String, title: String)
    case albumEditionDetail(releaseID: String, title: String)
    case recording(id: String, title: String)
    case recordingCredits(id: String, title: String)
    case releaseCredits(id: String, title: String)
    case musicalWork(id: String, title: String)
    case label(id: String, name: String)
    case history(artistID: String?, name: String?)
    case additionalArtwork(releaseID: String, title: String)
    case entity(type: MusicBrainzEntityType, id: String, title: String)
    case professionalCatalog(artistID: String, name: String, role: String)
}

struct MusicBrainzDestinationView: View {
    let destination: MusicBrainzDestination

    var body: some View {
        if MusicBrainzRuntime.shared.isEnabled {
            switch destination {
            case .explorer:
                MusicExplorerView()
            case let .genreExplorer(name):
                MusicGenreExplorerView(tag: name)
            case .upcomingReleases:
                UpcomingReleasesView()
            case let .upcomingReleaseDetail(releaseGroupID, title):
                UpcomingReleaseDetailView(releaseGroupID: releaseGroupID, initialTitle: title)
            case .releaseCalendar:
                ReleaseCalendarView()
            case .savedReleases:
                SavedReleasesView()
            case let .albumCountdown(releaseGroupID, title):
                AlbumCountdownView(releaseGroupID: releaseGroupID, initialTitle: title)
            case let .artistInformation(artistID, name):
                MusicArtistInformationView(artistID: artistID, initialName: name)
            case let .artistInformationByName(name):
                ResolvedMusicArtistView(artistName: name, mode: .information)
            case let .artistDiscography(artistID, name):
                MusicArtistDiscographyView(artistID: artistID, artistName: name)
            case let .artistDiscographyByName(name):
                ResolvedMusicArtistView(artistName: name, mode: .discography)
            case let .artistTimeline(artistID, name):
                ArtistTimelineView(artistID: artistID, artistName: name)
            case let .releaseGroup(id, title):
                ReleaseGroupDetailView(releaseGroupID: id, initialTitle: title)
            case let .albumEditions(releaseGroupID, title):
                AlbumEditionsView(releaseGroupID: releaseGroupID, title: title)
            case let .albumEditionDetail(releaseID, title):
                AlbumEditionDetailView(releaseID: releaseID, initialTitle: title)
            case let .recording(id, title):
                SongInformationView(recordingID: id, initialTitle: title)
            case let .recordingCredits(id, title):
                MusicCreditsView(recordingID: id, releaseID: nil, title: title)
            case let .releaseCredits(id, title):
                MusicCreditsView(recordingID: nil, releaseID: id, title: title)
            case let .musicalWork(id, title):
                MusicalWorkView(workID: id, initialTitle: title)
            case let .label(id, name):
                RecordLabelView(labelID: id, initialName: name)
            case let .history(artistID, name):
                MusicHistoryView(artistID: artistID, artistName: name)
            case let .additionalArtwork(releaseID, title):
                AdditionalArtworkView(releaseID: releaseID, title: title)
            case let .entity(type, id, title):
                MusicBrainzEntityDetailView(type: type, id: id, initialTitle: title)
            case let .professionalCatalog(artistID, name, role):
                MusicProfessionalCatalogView(artistID: artistID, artistName: name, role: role)
            }
        } else {
            ContentUnavailableView(
                "Music Metadata Unavailable",
                systemImage: "music.note.list",
                description: Text("MusicBrainz-powered metadata is currently turned off.")
            )
        }
    }
}

extension View {
    @ViewBuilder
    func musicBrainzNavigationRegistration() -> some View {
        navigationDestination(for: MusicBrainzDestination.self) { destination in
            MusicBrainzDestinationView(destination: destination)
        }
    }
}

enum MusicBrainzUIIntent: String, CaseIterable, Hashable, Sendable {
    case showUpcomingReleases = "ShowUpcomingReleases"
    case showAlbumCountdown = "ShowAlbumCountdown"
    case saveUpcomingRelease = "SaveUpcomingRelease"
    case showReleaseCalendar = "ShowReleaseCalendar"
    case showArtistDiscography = "ShowArtistDiscography"
    case showArtistInformation = "ShowArtistInformation"
    case showArtistRelationships = "ShowArtistRelationships"
    case showMusicCredits = "ShowMusicCredits"
    case showProducerCatalog = "ShowProducerCatalog"
    case showSongwriterCatalog = "ShowSongwriterCatalog"
    case showComposerCatalog = "ShowComposerCatalog"
    case showRecordingInformation = "ShowRecordingInformation"
    case showAlternativeRecordings = "ShowAlternativeRecordings"
    case showOriginalRecording = "ShowOriginalRecording"
    case showCoverVersions = "ShowCoverVersions"
    case showAlbumEditions = "ShowAlbumEditions"
    case compareAlbumEditions = "CompareAlbumEditions"
    case showRecordLabel = "ShowRecordLabel"
    case showLabelCatalog = "ShowLabelCatalog"
    case showMusicHistory = "ShowMusicHistory"
    case showReleaseAnniversary = "ShowReleaseAnniversary"
    case showArtistTimeline = "ShowArtistTimeline"
    case exploreMusicGenre = "ExploreMusicGenre"
    case exploreArtistCollaborations = "ExploreArtistCollaborations"
    case showAdditionalArtwork = "ShowAdditionalArtwork"
    case showMusicRelationships = "ShowMusicRelationships"
    case showMusicalWork = "ShowMusicalWork"
    case showMusicMetadata = "ShowMusicMetadata"
    case showRecordingLocations = "ShowRecordingLocations"
    case discoverRelatedMusic = "DiscoverRelatedMusic"
    case refreshMusicMetadata = "RefreshMusicMetadata"
}

struct MusicBrainzUIContext: Sendable, Hashable {
    var artistID: String?
    var artistName: String?
    var recordingID: String?
    var recordingTitle: String?
    var releaseGroupID: String?
    var releaseGroupTitle: String?
    var releaseID: String?
    var labelID: String?
    var labelName: String?
    var genreName: String?

    static let empty = MusicBrainzUIContext()
}

@MainActor
enum MusicBrainzUIIntentRouter {
    static func destination(
        for intent: MusicBrainzUIIntent,
        context: MusicBrainzUIContext,
        engine: MusicBrainzEngine? = MusicBrainzRuntime.shared.engine
    ) async -> MusicBrainzDestination? {
        guard FeatureFlags.isEnabled(FeatureFlags.musicExtraIntents), let engine else { return nil }
        switch intent {
        case .showUpcomingReleases:
            return .upcomingReleases
        case .showReleaseCalendar:
            return .releaseCalendar
        case .showAlbumCountdown:
            guard let id = context.releaseGroupID else { return nil }
            return .albumCountdown(releaseGroupID: id, title: context.releaseGroupTitle ?? "Release")
        case .saveUpcomingRelease:
            guard let id = context.releaseGroupID,
                  let group = try? await engine.catalog.releaseGroup(id: id, priority: .userInitiated) else { return nil }
            _ = await engine.releases.save(releaseGroup: group, reminder: true)
            return .savedReleases
        case .showArtistDiscography:
            if let id = context.artistID { return .artistDiscography(artistID: id, name: context.artistName ?? "Artist") }
            guard let name = context.artistName else { return nil }
            return .artistDiscographyByName(name: name)
        case .showArtistInformation, .showArtistRelationships, .showArtistTimeline, .exploreArtistCollaborations:
            if let id = context.artistID {
                return intent == .showArtistTimeline
                    ? .artistTimeline(artistID: id, name: context.artistName ?? "Artist")
                    : .artistInformation(artistID: id, name: context.artistName ?? "Artist")
            }
            guard let name = context.artistName else { return nil }
            return .artistInformationByName(name: name)
        case .showMusicCredits:
            if let id = context.recordingID { return .recordingCredits(id: id, title: context.recordingTitle ?? "Recording") }
            if let id = context.releaseID { return .releaseCredits(id: id, title: context.releaseGroupTitle ?? "Release") }
            return nil
        case .showAlternativeRecordings, .showCoverVersions:
            guard let recordingID = context.recordingID,
                  let recording = try? await engine.catalog.recording(id: recordingID, priority: .userInitiated) else { return nil }
            if let work = recording.relations?.compactMap({ $0.work }).first {
                return .musicalWork(id: work.id, title: work.title.isEmpty ? (context.recordingTitle ?? "Musical Work") : work.title)
            }
            return .recording(id: recordingID, title: context.recordingTitle ?? "Recording")
        case .showRecordingInformation, .showOriginalRecording, .showMusicMetadata, .showRecordingLocations:
            guard let id = context.recordingID else { return nil }
            return .recording(id: id, title: context.recordingTitle ?? "Recording")
        case .showMusicalWork:
            guard let recordingID = context.recordingID,
                  let recording = try? await engine.catalog.recording(id: recordingID, priority: .userInitiated),
                  let workID = recording.relations?.compactMap({ $0.work?.id }).first else { return nil }
            return .musicalWork(id: workID, title: context.recordingTitle ?? "Work")
        case .showAlbumEditions, .compareAlbumEditions:
            guard let id = context.releaseGroupID else { return nil }
            return .albumEditions(releaseGroupID: id, title: context.releaseGroupTitle ?? "Album")
        case .showRecordLabel, .showLabelCatalog:
            guard let id = context.labelID else { return nil }
            return .label(id: id, name: context.labelName ?? "Record Label")
        case .showMusicHistory, .showReleaseAnniversary:
            return .history(artistID: context.artistID, name: context.artistName)
        case .showAdditionalArtwork:
            guard let id = context.releaseID else { return nil }
            return .additionalArtwork(releaseID: id, title: context.releaseGroupTitle ?? "Artwork")
        case .showProducerCatalog, .showSongwriterCatalog, .showComposerCatalog:
            let role: String
            switch intent {
            case .showProducerCatalog: role = "producer"
            case .showSongwriterCatalog: role = "writer"
            default: role = "composer"
            }
            guard let recordingID = context.recordingID,
                  let recording = try? await engine.catalog.recording(id: recordingID, priority: .userInitiated),
                  let relation = recording.relations?.first(where: { relation in
                      guard let type = relation.type?.lowercased(), relation.artist != nil else { return false }
                      if role == "producer" { return type.contains("producer") }
                      if role == "composer" { return type.contains("composer") }
                      return type.contains("writer") || type.contains("lyricist") || type.contains("composer")
                  }),
                  let artist = relation.artist else { return nil }
            return .professionalCatalog(artistID: artist.id, name: artist.name, role: role)
        case .exploreMusicGenre:
            guard let genre = context.genreName else { return .explorer }
            return .genreExplorer(name: genre)
        case .discoverRelatedMusic:
            if let id = context.artistID { return .artistInformation(artistID: id, name: context.artistName ?? "Artist") }
            return .explorer
        case .showMusicRelationships:
            if let id = context.artistID { return .artistInformation(artistID: id, name: context.artistName ?? "Artist") }
            if let id = context.recordingID { return .recording(id: id, title: context.recordingTitle ?? "Recording") }
            return nil
        case .refreshMusicMetadata:
            for identifier in [context.artistID, context.recordingID, context.releaseGroupID, context.releaseID, context.labelID].compactMap({ $0 }) {
                await engine.cache.removeMatching(identifier)
            }
            return nil
        }
    }

    static func open(
        _ intent: MusicBrainzUIIntent,
        context: MusicBrainzUIContext,
        using openDestination: @escaping (MusicBrainzDestination) -> Void
    ) {
        Task(priority: .userInitiated) {
            if let destination = await destination(for: intent, context: context) {
                openDestination(destination)
            }
        }
    }
}
