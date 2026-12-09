import Foundation
import OpenTuneCore

@available(iOS 27.0, *)
@MainActor
extension SiriManager {
    /// Compound workflows treat an already-offline selection as a successful no-op; direct
    /// download intents still use `download` so they can explain that nothing was queued.
    func queueDownloadsIfNeeded(_ songs: [Song], title: String?) throws -> Int {
        let pending = songs.filter { !$0.isLocalTrack && !library.isDownloaded($0) && library.downloading[$0.videoId] == nil }
        guard !pending.isEmpty else { return 0 }
        return try download(pending, title: title)
    }

    func generatePlaylistAndPlay(prompt: String, name: String?, shuffle: ListenifyShuffleSetting?) async throws -> LocalPlaylist {
        var created: LocalPlaylist?
        try await executeWorkflow("generatePlaylistAndPlay", steps: [
            SiriWorkflowStep("generateAndSave") { manager in
                let result = try await manager.generatePlaylist(describing: prompt, name: name, save: true)
                guard let playlist = result.playlist else { throw SiriError.generationFailed }
                created = playlist
                return "saved \(playlist.songs.count) songs"
            } rollback: { manager in
                if let created { manager.library.deletePlaylist(created.id); manager.library.flushPersistence() }
            },
            SiriWorkflowStep("startPlayback") { manager in
                guard let playlist = created else { throw SiriError.playlistMissing }
                try manager.start(playlist.songs, source: manager.source(for: playlist), shuffle: shuffle)
                return "started playback"
            },
        ])
        guard let created else { throw SiriError.generationFailed }
        return created
    }

    func generatePlaylistAndDownload(prompt: String, name: String?) async throws -> (playlist: LocalPlaylist, queuedDownloads: Int) {
        var created: LocalPlaylist?
        var queued = 0
        try await executeWorkflow("generatePlaylistAndDownload", steps: [
            SiriWorkflowStep("generateAndSave") { manager in
                let result = try await manager.generatePlaylist(describing: prompt, name: name, save: true)
                guard let playlist = result.playlist else { throw SiriError.generationFailed }
                created = playlist
                return "saved \(playlist.songs.count) songs"
            } rollback: { manager in
                if let created { manager.library.deletePlaylist(created.id); manager.library.flushPersistence() }
            },
            SiriWorkflowStep("queueDownloads") { manager in
                guard let playlist = created else { throw SiriError.playlistMissing }
                queued = try manager.queueDownloadsIfNeeded(playlist.songs, title: playlist.name)
                return "queued \(queued) downloads"
            },
        ])
        guard let created else { throw SiriError.generationFailed }
        return (created, queued)
    }

    func addSongToPlaylistAndPlayNext(songEntity: ListenifySong, playlistEntity: ListenifyPlaylist) async throws -> (playlist: LocalPlaylist, added: Int) {
        let song = try song(for: songEntity)
        var added = 0
        var updated: LocalPlaylist?
        try await executeWorkflow("addSongToPlaylistAndPlayNext", steps: [
            SiriWorkflowStep("addToPlaylist") { manager in
                let result = try manager.add([song], to: playlistEntity)
                added = result.added
                updated = result.playlist
                return added == 0 ? "already present" : "added"
            } rollback: { manager in
                if added > 0 { _ = try? manager.remove(songEntity, from: playlistEntity) }
            },
            SiriWorkflowStep("playNext") { manager in
                try manager.enqueue([song], next: true)
                return "queued next"
            },
        ])
        guard let updated else { throw SiriError.playlistMissing }
        return (updated, added)
    }

    func startPlaylistDJ(playlistEntity: ListenifyPlaylist, mood: ListenifyMood?) async throws -> String {
        let playlist = try playlist(for: playlistEntity)
        guard !playlist.songs.isEmpty else { throw SiriError.emptyPlaylist }
        var direction = ""
        try await executeWorkflow("startPlaylistDJ", steps: [
            SiriWorkflowStep("startSeededDJ") { manager in
                direction = try await manager.startDJ(mode: mood == nil ? .mix : .mood, instruction: mood?.rawValue, seed: playlist.songs)
                return direction
            },
        ])
        return direction
    }

    func createStatisticsPlaylist(period: ListenifyPeriod, name: String?, limit: Int, play: Bool) async throws -> LocalPlaylist {
        var created: LocalPlaylist?
        try await executeWorkflow("createStatisticsPlaylist", steps: [
            SiriWorkflowStep("readStatistics") { manager in
                let songs = try await manager.topSongs(period, limit: limit)
                let fallback = String(localized: "Top Songs")
                created = try manager.createPlaylist(named: name ?? fallback, songs: songs)
                return "saved \(songs.count) songs"
            } rollback: { manager in
                if let created { manager.library.deletePlaylist(created.id); manager.library.flushPersistence() }
            },
            SiriWorkflowStep("startPlayback", required: play) { manager in
                guard play else { return "playback not requested" }
                guard let playlist = created else { throw SiriError.playlistMissing }
                try manager.start(playlist.songs, source: manager.source(for: playlist))
                return "started playback"
            },
        ])
        guard let created else { throw SiriError.noStatistics }
        return created
    }

    func mergeAndDeduplicatePlaylists(_ entities: [ListenifyPlaylist], name: String) async throws -> (playlist: LocalPlaylist, removedDuplicates: Int) {
        var created: LocalPlaylist?
        var removed = 0
        try await executeWorkflow("mergeAndDeduplicatePlaylists", steps: [
            SiriWorkflowStep("merge") { manager in
                created = try manager.merge(entities, named: name)
                return "merged"
            } rollback: { manager in
                if let created { manager.library.deletePlaylist(created.id); manager.library.flushPersistence() }
            },
            SiriWorkflowStep("deduplicate") { manager in
                guard let playlist = created else { throw SiriError.playlistMissing }
                removed = try manager.removeDuplicates(in: manager.entity(playlist))
                return "removed \(removed)"
            },
        ])
        guard let created else { throw SiriError.playlistMissing }
        return (created, removed)
    }

    func prepareOfflineMusic(source: ListenifyPlaylistSource, name: String?, limit: Int, savePlaylist: Bool) async throws -> (playlist: LocalPlaylist?, queuedDownloads: Int) {
        var created: LocalPlaylist?
        var queued = 0
        try await executeWorkflow("prepareOfflineMusic", steps: [
            SiriWorkflowStep("selectSongs") { manager in
                let songs = try await manager.songs(from: source, limit: limit)
                if savePlaylist {
                    let fallback = String(localized: "Offline Music")
                    created = try manager.createPlaylist(named: name ?? fallback, songs: songs)
                } else {
                    // Keep the songs alive for the download step through the playlist resolver cache.
                    manager.resolver.remember(songs)
                }
                return "selected \(songs.count) songs"
            } rollback: { manager in
                if let created { manager.library.deletePlaylist(created.id); manager.library.flushPersistence() }
            },
            SiriWorkflowStep("queueDownloads") { manager in
                let songs: [Song]
                if let playlist = created {
                    songs = playlist.songs
                } else {
                    songs = try await manager.songs(from: source, limit: limit)
                }
                queued = try manager.queueDownloadsIfNeeded(songs, title: created?.name ?? name)
                return "queued \(queued) downloads"
            },
        ])
        return (created, queued)
    }

    func applyAudioAndPlay(setting: ListenifyAudioSetting?, collection: ListenifyLibraryCollection, shuffle: ListenifyShuffleSetting?) async throws -> Int {
        var count = 0
        var previousEnabled: Bool?
        try await executeWorkflow("applyAudioAndPlay", steps: [
            SiriWorkflowStep("configureAudio", required: setting != nil, action: { manager in
                if let setting {
                    previousEnabled = manager.isEnabled(setting)
                    try manager.setAudioSetting(setting, enabled: true)
                }
                return "configured"
            }, rollback: { manager in
                if let setting, let previousEnabled {
                    try? manager.setAudioSetting(setting, enabled: previousEnabled)
                }
            }),
            SiriWorkflowStep("startPlayback") { manager in
                count = try manager.playCollection(collection, shuffle: shuffle)
                return "playing \(count) songs"
            },
        ])
        return count
    }

    func createRediscoveryPlaylist(name: String?, limit: Int, play: Bool) async throws -> LocalPlaylist {
        var created: LocalPlaylist?
        try await executeWorkflow("createRediscoveryPlaylist", steps: [
            SiriWorkflowStep("findForgottenFavorites") { manager in
                let songs = try await manager.recommendations(.rediscover, limit: limit)
                created = try manager.createPlaylist(named: name ?? String(localized: "Rediscover"), songs: songs)
                return "saved \(songs.count) songs"
            } rollback: { manager in
                if let created { manager.library.deletePlaylist(created.id); manager.library.flushPersistence() }
            },
            SiriWorkflowStep("startPlayback", required: play) { manager in
                guard play else { return "playback not requested" }
                guard let playlist = created else { throw SiriError.playlistMissing }
                try manager.start(playlist.songs, source: manager.source(for: playlist), shuffle: .smart)
                return "started playback"
            },
        ])
        guard let created else { throw SiriError.noRecommendations }
        return created
    }

    func createDurationPlaylist(source: ListenifyPlaylistSource, minutes: Int, name: String?, play: Bool) async throws -> LocalPlaylist {
        guard minutes >= 5, minutes <= 1_440 else { throw SiriError.invalidMinutes }
        var created: LocalPlaylist?
        try await executeWorkflow("createDurationPlaylist", steps: [
            SiriWorkflowStep("selectWithinDuration") { manager in
                let candidates = try await manager.songs(from: source, limit: 500)
                let targetMs = Int64(minutes) * 60_000
                var total: Int64 = 0
                var selected: [Song] = []
                for song in candidates where total < targetMs {
                    selected.append(song)
                    total += max(song.durationMs, 30_000)
                }
                guard !selected.isEmpty else { throw SiriError.emptyCollection(String(localized: "that source")) }
                created = try manager.createPlaylist(named: name ?? "\(minutes) Minute Mix", songs: selected)
                return "selected \(selected.count) songs"
            } rollback: { manager in
                if let created { manager.library.deletePlaylist(created.id); manager.library.flushPersistence() }
            },
            SiriWorkflowStep("startPlayback", required: play) { manager in
                guard play else { return "playback not requested" }
                guard let playlist = created else { throw SiriError.playlistMissing }
                try manager.start(playlist.songs, source: manager.source(for: playlist))
                return "started playback"
            },
        ])
        guard let created else { throw SiriError.emptyCollection(String(localized: "that source")) }
        return created
    }

    func prepareFavoritesOfflineWithLyrics(limit: Int) async throws -> (queuedDownloads: Int, lyricsPreparationEnabled: Bool) {
        var queued = 0
        var lyricsEnabled = false
        try await executeWorkflow("prepareFavoritesOfflineWithLyrics", steps: [
            SiriWorkflowStep("downloadFavorites") { manager in
                let favorites = Array(manager.library.liked.prefix(max(1, min(limit, 500))))
                guard !favorites.isEmpty else { throw SiriError.emptyFavorites }
                queued = try manager.queueDownloadsIfNeeded(favorites, title: String(localized: "Liked Songs"))
                return "queued \(queued) downloads"
            },
            SiriWorkflowStep("prepareLyrics", required: false) { manager in
                let favorites = Array(manager.library.liked.prefix(max(1, min(limit, 500))))
                let translations = LyricsTranslationManager.shared
                lyricsEnabled = translations.isAutomaticTranslationEnabled
                guard lyricsEnabled else { throw SiriError.featureUnavailable(String(localized: "automatic lyrics translation")) }
                for song in favorites.prefix(25) {
                    await translations.requestTranslation(for: song, target: translations.effectiveTargetLanguage(), priority: .downloaded)
                }
                return "preparing lyrics"
            },
        ])
        return (queued, lyricsEnabled)
    }
}
