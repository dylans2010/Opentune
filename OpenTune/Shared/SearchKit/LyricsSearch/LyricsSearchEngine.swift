import Foundation
import OpenTuneCore

actor LyricsSearchEngine {
    static let ingestBatchLimit = 200
    static let rememberedKeyLimit = 6_000

    private let index: SearchIndex
    private var ingestedKeys = Set<String>()
    private var indexedVideoIDs: Set<String>?
    private var videoIDsWithoutLyrics = Set<String>()

    init(index: SearchIndex) {
        self.index = index
    }

    func ingest(_ lyrics: Lyrics, translatedLines: [String]?, for song: Song) async {
        guard !song.videoId.isEmpty else { return }
        let text = lyrics.fullText
        guard text.contains(where: { $0.isLetter || $0.isNumber }) else { return }
        let translated = translatedLines?.joined(separator: "\n")
        let key = song.videoId + "|" + Lyrics.contentHash(for: text + "\u{1F}" + (translated ?? ""))
        guard !ingestedKeys.contains(key) else { return }
        await index.indexLyrics(for: song, text: text, translatedText: translated)
        if ingestedKeys.count >= Self.rememberedKeyLimit { ingestedKeys.removeAll(keepingCapacity: true) }
        ingestedKeys.insert(key)
        videoIDsWithoutLyrics.remove(song.videoId)
        indexedVideoIDs?.insert(song.videoId)
    }

    func ingestCachedLyrics(for songs: [Song]) async {
        if indexedVideoIDs == nil {
            let stored = await index.indexedLyricsVideoIDs()
            indexedVideoIDs = stored.union(indexedVideoIDs ?? [])
        }
        var inspected = 0
        for song in songs {
            if Task.isCancelled || inspected >= Self.ingestBatchLimit { break }
            let identifier = song.videoId
            guard !identifier.isEmpty, indexedVideoIDs?.contains(identifier) != true,
                  !videoIDsWithoutLyrics.contains(identifier) else { continue }
            inspected += 1
            var lyrics = await AuthoritativeLyricsStore.shared.lyrics(for: identifier)
            if lyrics == nil {
                lyrics = await LyricsCache.shared.get(videoId: identifier)
            }
            if let lyrics {
                await ingest(lyrics, translatedLines: nil, for: song)
                indexedVideoIDs?.insert(identifier)
            } else {
                videoIDsWithoutLyrics.insert(identifier)
            }
            await Task.yield()
        }
    }

    func search(_ query: SearchAnalyzedQuery, limit: Int) async -> [SearchCandidate] {
        guard limit > 0, !Task.isCancelled else { return [] }
        let tokens = query.contentTokens.isEmpty ? query.tokens : query.contentTokens
        let isUnsegmented = tokens.contains { SearchIndexFuzzyLookup.isUnsegmented($0) && $0.count >= 2 }
        guard query.hasQuotedPhrase || query.contentTokens.count >= 2 || isUnsegmented else { return [] }
        return await index.searchLyrics(query, limit: limit)
    }
}
