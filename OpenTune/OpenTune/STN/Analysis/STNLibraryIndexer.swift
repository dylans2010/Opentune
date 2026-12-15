import Foundation
import NaturalLanguage
import OpenTuneCore

enum STNLibraryIndexer {
    static func tracks(in store: LibraryStore) async throws -> [String: STNTrack] {
        let snapshot = store.snapshot()
        let memory = await MusicMemoryStore.shared.snapshot()
        let month = StatisticsPeriod.month(containing: StatisticsDay.today())
        let stats = try? await ListeningStatisticsStore.shared.summary(for: month, limit: 50)
        let rotation = Set(stats?.topSongs.filter { $0.plays > 1 }.map(\.key) ?? [])
        let liked = Set(snapshot.liked.map(\.id))
        var tracks = [String: STNTrack]()
        let now = Date()
        for song in snapshot.allLibrarySongs where !song.isLocalTrack {
            try Task.checkCancellation()
            var record = STNTrack(song: song, favorite: liked.contains(song.id))
            record.added = snapshot.songAddedDates[song.id]
            record.memoryAffinity = memory.preference(for: song, now: now)
            tracks[song.id] = record
        }
        for playlist in snapshot.playlists {
            for id in Set(playlist.songs.map(\.id)) { tracks[id]?.playlists += 1 }
        }
        for item in snapshot.downloads { tracks[item.id]?.downloadDate = item.savedAt }
        for skip in store.skips { tracks[skip.videoId]?.skips += 1 }
        let calendar = Calendar.current
        var artistCounts: [String: Int] = [:]
        for play in snapshot.history {
            try Task.checkCancellation()
            let id = play.song.id
            guard var item = tracks[id] else { continue }
            item.plays += 1
            artistCounts[item.artist, default: 0] += 1
            let age = now.timeIntervalSince(play.playedAt) / 86400
            if (0..<7).contains(age) { item.recentPlays = (item.recentPlays ?? 0) + 1 }
            if (7..<14).contains(age) { item.previousPlays = (item.previousPlays ?? 0) + 1 }
            var weekdays = item.weekdayPlays ?? Array(repeating: 0, count: 7)
            weekdays[calendar.component(.weekday, from: play.playedAt) - 1] += 1
            item.weekdayPlays = weekdays
            var seasons = item.seasonalPlays ?? Array(repeating: 0, count: 4)
            seasons[STNContextEngine.season(play.playedAt)] += 1
            item.seasonalPlays = seasons
            item.lastPlayed = max(item.lastPlayed ?? .distantPast, play.playedAt)
            item.dayparts[calendar.component(.hour, from: play.playedAt) / 6] += 1
            if let completed = play.completed {
                item.measured += 1
                if completed { item.completions += 1 }
            }
            item.inRotation = item.plays >= 5 || rotation.contains(id)
            tracks[id] = item
        }
        for (id, track) in tracks { tracks[id]?.artistPlays = artistCounts[track.artist, default: 0] }
        return tracks
    }

    static func inspect(_ original: STNIndexEntry, store: LibraryStore, decode: Bool) async throws -> STNIndexEntry {
        var entry = original
        let song = entry.track.song
        let id = song.id
        var analysis = entry.analysis ?? STNAnalysis()
        if let artist = song.artistId, let metadata = await ArtistMetadataManager.shared.cached(for: artist) {
            if let count = metadata.playcount(for: song) { entry.track.mainstream = count >= 100_000_000 }
            else if let listeners = metadata.spotifyMonthlyListeners { entry.track.mainstream = listeners >= 10_000_000 }
        }
        var lyrics = await AuthoritativeLyricsStore.shared.lyrics(for: id)
        if lyrics == nil { lyrics = await LyricsCache.shared.get(videoId: id) }
        lyrics = lyrics?.applyingOffset(store.lyricOffset(for: id))
        var translations: [String: String] = [:]
        if let lyrics {
            let manager = LyricsTranslationManager.shared
            for target in [Locale.Language(identifier: "en"), manager.targetLanguage(for: lyrics)].compactMap({ $0 }) {
                if let cached = await manager.cachedTranslationAgainstCachedLyrics(for: song, target: target) {
                    for line in cached.lines { translations[line.original] = line.translated }
                    break
                }
            }
        }
        let fingerprint = lyrics.flatMap { try? JSONEncoder().encode($0) }.map {
            CacheStorage.fnv1a(String(decoding: $0, as: UTF8.self) + translations.values.sorted().joined())
        }
        var audio = await AudioAnalysisStore.shared.cached(id)
        if let cached = audio, let saved = entry.track.downloadDate, cached.analyzedAt < saved {
            audio = nil
        }
        if audio == nil, decode, entry.track.downloadDate != nil, let file = store.downloadedFile(id) {
            try Task.checkCancellation()
            let key = await AudioAnalysisCoordinator.albumKey(for: song)
            if let result = try? await AudioFileAnalyzer.analyze(fileURL: file, videoId: id) {
                try Task.checkCancellation()
                await AudioAnalysisStore.shared.store(result, albumKey: key)
                audio = result
            }
        }
        try Task.checkCancellation()
        if analysis.artwork == nil { analysis.artwork = await STNColorEngine.artwork(song.thumbnailUrl) }
        if analysis.lyricsHash != fingerprint || analysis.audioDate != audio?.analyzedAt {
            analysis.lyricsHash = fingerprint
            analysis.audioDate = audio?.analyzedAt
            analysis.bpm = audio?.tempoBPM
            analysis.language = lyrics.flatMap { NLLanguageRecognizer.dominantLanguage(for: String($0.fullText.prefix(2_000)))?.rawValue }
            analysis.segments = STNSegmentAnalyzer.analyze(lyrics: lyrics, audio: audio, song: song,
                                                           translations: translations, language: analysis.language)
        }
        entry.analysis = analysis
        entry.checkedAt = .now
        return entry
    }
}
