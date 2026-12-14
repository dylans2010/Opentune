import Foundation
import OpenTuneCore

@MainActor
extension SiriManager {
    private func requireMusicBrainz() throws -> MusicBrainzEngine {
        guard FeatureFlags.isEnabled(FeatureFlags.musicExtraIntents),
              let engine = MusicBrainzRuntime.shared.engine else {
            throw SiriError.featureUnavailable(String(localized: "Music metadata"))
        }
        return engine
    }


    @available(iOS 27.3, *)
    private func routeMusicBrainzEntity(_ entity: ListenifyMusicBrainzEntity, type: MusicBrainzEntityType, action: ListenifyMusicMetadataAction) -> Bool {
        let destination: MusicBrainzDestination?
        switch type {
        case .artist:
            destination = action == .artistDiscography
                ? .artistDiscography(artistID: entity.mbid, name: entity.title)
                : .artistInformation(artistID: entity.mbid, name: entity.title)
        case .recording:
            destination = action == .songCredits
                ? .recordingCredits(id: entity.mbid, title: entity.title)
                : .recording(id: entity.mbid, title: entity.title)
        case .releaseGroup:
            destination = action == .releaseDate
                ? .albumCountdown(releaseGroupID: entity.mbid, title: entity.title)
                : .albumEditions(releaseGroupID: entity.mbid, title: entity.title)
        case .release:
            destination = .albumEditionDetail(releaseID: entity.mbid, title: entity.title)
        case .work:
            destination = .musicalWork(id: entity.mbid, title: entity.title)
        case .label:
            destination = .label(id: entity.mbid, name: entity.title)
        case .area, .place, .event, .instrument, .series:
            destination = .entity(type: type, id: entity.mbid, title: entity.title)
        case .tag, .url:
            destination = nil
        }
        guard let destination else { return false }
        navigator.open(tab: .search, [.musicBrainz(destination)])
        return true
    }

    func openMusicBrainzUpcomingReleases() throws -> String {
        _ = try requireMusicBrainz()
        navigator.open(tab: .search, [.musicBrainz(.upcomingReleases)])
        return String(localized: "Opening upcoming releases in Listenify.")
    }

    @available(iOS 27.3, *)
    func openMusicBrainzMetadata(action: ListenifyMusicMetadataAction, entity: ListenifyMusicBrainzEntity?, query: String?) async throws -> String {
        let engine = try requireMusicBrainz()
        let trimmed = (query?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? entity?.title
        let current = player.current

        if let entity,
           let type = MusicBrainzEntityType(rawValue: entity.entityType),
           routeMusicBrainzEntity(entity, type: type, action: action) {
            return String(localized: "Opening \(entity.title) in Listenify.")
        }

        switch action {
        case .artistDiscography, .artistInformation, .artistCollaborations, .releaseAnniversaries:
            let name = trimmed?.isEmpty == false ? trimmed! : current?.artist ?? ""
            guard !name.isEmpty else { throw SiriError.nothingMatched(String(localized: "an artist")) }
            guard let resolution = try await engine.resolver.resolveArtist(name: name, priority: .userInitiated) else {
                throw SiriError.nothingMatched(name)
            }
            let destination: MusicBrainzDestination
            let spoken: String
            switch action {
            case .artistDiscography:
                destination = .artistDiscography(artistID: resolution.artist.id, name: resolution.artist.name)
                spoken = String(localized: "Opening the cataloged discography for \(resolution.artist.name).")
            case .artistInformation, .artistCollaborations:
                destination = .artistInformation(artistID: resolution.artist.id, name: resolution.artist.name)
                spoken = String(localized: "Opening music relationships for \(resolution.artist.name).")
            default:
                destination = .history(artistID: resolution.artist.id, name: resolution.artist.name)
                spoken = String(localized: "Opening release history for \(resolution.artist.name).")
            }
            navigator.open(tab: .search, [.musicBrainz(destination)])
            return spoken

        case .songCredits, .alternativeVersions, .producerCatalog, .songwriterCatalog, .composerCatalog:
            let seed: Song
            if let trimmed, !trimmed.isEmpty {
                seed = Song(videoId: "siri-query:\(trimmed)", title: trimmed, artist: current?.artist ?? "")
            } else if let current {
                seed = current
            } else {
                throw SiriError.nothingPlaying
            }
            guard let resolution = try await engine.resolver.resolveSong(seed, priority: .userInitiated) else {
                throw SiriError.nothingMatched(seed.title)
            }
            if action == .songCredits {
                navigator.open(tab: .search, [.musicBrainz(.recordingCredits(id: resolution.recording.id, title: resolution.recording.title))])
                return String(localized: "Opening credits for \(resolution.recording.title).")
            }
            if action == .producerCatalog || action == .songwriterCatalog || action == .composerCatalog {
                let wanted = action == .producerCatalog ? "producer" : action == .composerCatalog ? "composer" : "writer"
                guard let relation = resolution.recording.relations?.first(where: { relation in
                    guard let type = relation.type?.lowercased(), relation.artist != nil else { return false }
                    if wanted == "producer" { return type.contains("producer") }
                    if wanted == "composer" { return type.contains("composer") }
                    return type.contains("writer") || type.contains("lyricist") || type.contains("composer")
                }), let artist = relation.artist else {
                    throw SiriError.nothingMatched(String(localized: wanted == "producer" ? "a cataloged producer" : "a cataloged songwriter"))
                }
                navigator.open(tab: .search, [.musicBrainz(.professionalCatalog(artistID: artist.id, name: artist.name, role: wanted))])
                return String(localized: "Opening cataloged \(wanted) credits for \(artist.name).")
            }
            navigator.open(tab: .search, [.musicBrainz(.recording(id: resolution.recording.id, title: resolution.recording.title))])
            return String(localized: "Opening recording information for \(resolution.recording.title).")

        case .albumEditions:
            let title = trimmed?.isEmpty == false ? trimmed! : current?.albumName ?? current?.title ?? ""
            let artist = current?.artist ?? ""
            guard !title.isEmpty else { throw SiriError.nothingMatched(String(localized: "an album")) }
            guard let resolution = try await engine.resolver.resolveReleaseGroup(title: title, artist: artist, priority: .userInitiated) else {
                throw SiriError.nothingMatched(title)
            }
            navigator.open(tab: .search, [.musicBrainz(.albumEditions(releaseGroupID: resolution.releaseGroup.id, title: resolution.releaseGroup.title))])
            return String(localized: "Opening editions of \(resolution.releaseGroup.title).")

        case .releaseDate, .saveRelease:
            let title = trimmed?.isEmpty == false ? trimmed! : current?.albumName ?? current?.title ?? ""
            let artist = current?.artist ?? ""
            guard !title.isEmpty else { throw SiriError.nothingMatched(String(localized: "an album")) }
            guard let resolution = try await engine.resolver.resolveReleaseGroup(title: title, artist: artist, priority: .userInitiated) else {
                throw SiriError.nothingMatched(title)
            }
            if action == .saveRelease {
                var saved = await engine.releases.save(releaseGroup: resolution.releaseGroup, reminder: true)
                if let notificationID = await MusicBrainzNotificationService.shared.scheduleReminder(for: saved) {
                    saved.reminderNotificationID = notificationID
                    await engine.releases.updateSavedRelease(saved)
                }
                navigator.open(tab: .search, [.musicBrainz(.savedReleases)])
                return String(localized: "Saved \(resolution.releaseGroup.title) for release updates.")
            }
            navigator.open(tab: .search, [.musicBrainz(.albumCountdown(releaseGroupID: resolution.releaseGroup.id, title: resolution.releaseGroup.title))])
            if let date = resolution.releaseGroup.firstReleaseDate {
                return String(localized: "\(resolution.releaseGroup.title) is cataloged with release date \(date.displayText). Opening its countdown.")
            }
            return String(localized: "The music catalog has no precise release date for \(resolution.releaseGroup.title). Opening its catalog entry.")

        case .savedReleases:
            navigator.open(tab: .search, [.musicBrainz(.savedReleases)])
            return String(localized: "Opening your saved upcoming releases.")

        case .releasesOnThisDay:
            let artistName = trimmed?.isEmpty == false ? trimmed! : current?.artist
            if let artistName,
               let resolution = try? await engine.resolver.resolveArtist(name: artistName, priority: .userInitiated) {
                navigator.open(tab: .search, [.musicBrainz(.history(artistID: resolution.artist.id, name: resolution.artist.name))])
            } else {
                navigator.open(tab: .search, [.musicBrainz(.history(artistID: nil, name: nil))])
            }
            return String(localized: "Opening releases cataloged on this day.")

        case .recordLabel:
            let name = trimmed?.isEmpty == false ? trimmed! : current?.recordLabel ?? ""
            guard !name.isEmpty else { throw SiriError.nothingMatched(String(localized: "a record label")) }
            let matches = try await engine.search.searchLabels(name, limit: 3)
            guard let label = matches.first else { throw SiriError.nothingMatched(name) }
            navigator.open(tab: .search, [.musicBrainz(.label(id: label.id, name: label.name))])
            return String(localized: "Opening \(label.name).")

        case .genreMusic:
            if let trimmed, !trimmed.isEmpty {
                navigator.open(tab: .search, [.musicBrainz(.genreExplorer(name: trimmed))])
                return String(localized: "Opening music cataloged with the \(trimmed) tag.")
            }
            navigator.open(tab: .search, [.musicBrainz(.explorer)])
            return String(localized: "Opening Music Explorer.")
        }
    }
}
