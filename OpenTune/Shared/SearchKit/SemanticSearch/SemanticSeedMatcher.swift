import Foundation
import OpenTuneCore

struct SemanticSeedMatcher: Sendable {
    private static let eraWindow = 3
    private static let cancellationStride = 512
    private static let maximumNearSeeds = 8
    private static let maximumSeedYears = 16

    private struct Profile {
        var seedIndices = Set<Int>()
        var artists = Set<String>()
        var albums = Set<String>()
        var genres = Set<String>()
        var genreLabels = Set<String>()
        var years: [Int] = []
        var isArtistSeed = false
    }

    func matches(seed rawSeed: String, in index: SemanticLibraryIndex, limit: Int) -> [(song: Song, score: Double)] {
        let seed = SearchText.normalizedKey(rawSeed)
        guard !seed.isEmpty, limit > 0, !index.songs.isEmpty else { return [] }
        let empty = " "
        var labelCache: [String: Set<String>] = [:]
        guard let profile = profile(for: seed, in: index, labelCache: &labelCache) else { return [] }
        var scored: [(song: Song, score: Double)] = []
        for (position, entry) in index.entries.enumerated() {
            if position % Self.cancellationStride == 0, Task.isCancelled { return [] }
            let song = index.songs[position]
            if profile.seedIndices.contains(position) {
                if profile.isArtistSeed { scored.append((song, 0.55)) }
                continue
            }
            var bases: [Double] = []
            if entry.artists.contains(where: profile.artists.contains) {
                bases.append(profile.isArtistSeed ? 0.55 : 0.85)
            }
            if entry.albumText != empty, profile.albums.contains(entry.albumText) {
                bases.append(0.75)
            }
            if entry.genreText != empty {
                if profile.genres.contains(entry.genreText) {
                    bases.append(0.6)
                } else if !profile.genreLabels.isDisjoint(with: genreLabels(for: entry.genreText, cache: &labelCache)) {
                    bases.append(0.5)
                }
            }
            guard var score = bases.max() else { continue }
            if bases.count > 1 { score += 0.05 }
            if let year = song.releaseYear, profile.years.contains(where: { abs($0 - year) <= Self.eraWindow }) { score += 0.1 }
            scored.append((song, min(score, 0.95)))
        }
        scored.sort { $0.score == $1.score ? $0.song.videoId < $1.song.videoId : $0.score > $1.score }
        return Array(scored.prefix(limit))
    }

    private func profile(for seed: String, in index: SemanticLibraryIndex, labelCache: inout [String: Set<String>]) -> Profile? {
        var songSeeds: [Int] = []
        var artistSeeds: [Int] = []
        var nearSeeds: [Int] = []
        let allowsNearMatch = seed.count >= 5
        let paddedSeed = " " + seed + " "
        let empty = " "
        for (position, entry) in index.entries.enumerated() {
            if position % Self.cancellationStride == 0, Task.isCancelled { return nil }
            if entry.artists.contains(seed) {
                artistSeeds.append(position)
                continue
            }
            let primaryArtist = entry.artists.first ?? ""
            if entry.titleText == paddedSeed || entry.albumText == paddedSeed {
                songSeeds.append(position)
                continue
            }
            let title = String(entry.titleText.dropFirst().dropLast())
            if seed.count > title.count, seed == title + " " + primaryArtist || seed == primaryArtist + " " + title {
                songSeeds.append(position)
                continue
            }
            guard allowsNearMatch, songSeeds.isEmpty, artistSeeds.isEmpty, nearSeeds.count < Self.maximumNearSeeds,
                  abs(title.count - seed.count) <= 1 || abs(primaryArtist.count - seed.count) <= 1 else { continue }
            if SearchEditDistance.distance(title, seed, limit: 1) != nil
                || SearchEditDistance.distance(primaryArtist, seed, limit: 1) != nil {
                nearSeeds.append(position)
            }
        }
        var profile = Profile()
        let seeds: [Int]
        if !artistSeeds.isEmpty {
            seeds = artistSeeds
            profile.isArtistSeed = true
            profile.artists = [seed]
        } else if !songSeeds.isEmpty {
            seeds = songSeeds
        } else if !nearSeeds.isEmpty {
            seeds = nearSeeds
        } else {
            return nil
        }
        for position in seeds {
            let entry = index.entries[position]
            profile.seedIndices.insert(position)
            if !profile.isArtistSeed {
                profile.artists.formUnion(entry.artists)
                if entry.albumText != empty { profile.albums.insert(entry.albumText) }
            }
            if entry.genreText != empty {
                profile.genres.insert(entry.genreText)
                profile.genreLabels.formUnion(genreLabels(for: entry.genreText, cache: &labelCache))
            }
            if let year = index.songs[position].releaseYear, !profile.years.contains(year), profile.years.count < Self.maximumSeedYears {
                profile.years.append(year)
            }
        }
        profile.artists.remove("")
        return profile
    }

    private func genreLabels(for paddedGenre: String, cache: inout [String: Set<String>]) -> Set<String> {
        if let cached = cache[paddedGenre] { return cached }
        var labels = Set<String>()
        for term in SearchQueryVocabulary.genres where term.paddedPhrases.contains(where: { paddedGenre.contains($0) }) {
            labels.insert(term.label)
        }
        cache[paddedGenre] = labels
        return labels
    }
}
