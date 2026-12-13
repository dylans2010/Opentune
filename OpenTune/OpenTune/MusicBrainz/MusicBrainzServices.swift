import Foundation
import OpenTuneCore

enum MusicBrainzNormalization {
    static func normalized(_ value: String) -> String {
        let folded = value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        let scalars = folded.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : " "
        }
        return String(scalars).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func luceneQuoted(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    static func fuzzyLuceneQuery(_ value: String) -> String? {
        let terms = normalized(value).split(separator: " ").map(String.init).filter { !$0.isEmpty }
        guard !terms.isEmpty else { return nil }
        return terms.map { "\($0)~0.8" }.joined(separator: " AND ")
    }

    static func tokenOverlap(_ lhs: String, _ rhs: String) -> Double {
        let a = Set(normalized(lhs).split(separator: " "))
        let b = Set(normalized(rhs).split(separator: " "))
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        return Double(a.intersection(b).count) / Double(a.union(b).count)
    }


    static func editSimilarity(_ lhs: String, _ rhs: String) -> Double {
        let a = Array(normalized(lhs).replacingOccurrences(of: " ", with: ""))
        let b = Array(normalized(rhs).replacingOccurrences(of: " ", with: ""))
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var previous = Array(0...b.count)
        for (row, left) in a.enumerated() {
            var current = [row + 1]
            for (column, right) in b.enumerated() {
                let substitution = previous[column] + (left == right ? 0 : 1)
                current.append(min(previous[column + 1] + 1, current[column] + 1, substitution))
            }
            previous = current
        }
        return max(0, 1 - Double(previous[b.count]) / Double(max(a.count, b.count)))
    }
}

struct MusicBrainzArtistResolution: Sendable {
    var artist: MusicBrainzArtist
    var confidence: Double
    var ambiguous: Bool
    var matchedFields: [String]
}

struct MusicBrainzRecordingResolution: Sendable {
    var recording: MusicBrainzRecording
    var confidence: Double
    var ambiguous: Bool
    var matchedFields: [String]
}

struct MusicBrainzReleaseGroupResolution: Sendable {
    var releaseGroup: MusicBrainzReleaseGroup
    var confidence: Double
    var ambiguous: Bool
    var matchedFields: [String]
}

struct MusicBrainzEntityResolver: Sendable {
    static let linkSchemaVersion = 3

    var client: MusicBrainzAPIClient
    var store: MusicBrainzStore

    func resolveArtist(name: String, localID: String? = nil, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzArtistResolution? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let localID,
           let existing = await store.link(localKind: .artist, localID: localID),
           existing.entityType == .artist,
           existing.schemaVersion == Self.linkSchemaVersion,
           Date().timeIntervalSince(existing.verifiedAt) < 30 * 86_400,
           let artist = try? await client.lookupArtist(existing.mbid, priority: priority) {
            return MusicBrainzArtistResolution(artist: artist, confidence: existing.confidence, ambiguous: existing.ambiguous, matchedFields: existing.matchedFields)
        }
        guard !trimmed.isEmpty else { return nil }
        let query = "artist:\(MusicBrainzNormalization.luceneQuoted(trimmed))"
        var response = try await client.search(.artist, query: query, payload: MusicBrainzArtist.self, limit: 8, priority: priority)
        if response.results.isEmpty, let fuzzyQuery = MusicBrainzNormalization.fuzzyLuceneQuery(trimmed) {
            response = try await client.search(.artist, query: fuzzyQuery, payload: MusicBrainzArtist.self, limit: 8, priority: priority)
        }
        let normalized = MusicBrainzNormalization.normalized(trimmed)
        let scored = response.results.map { artist -> (MusicBrainzArtist, Double, [String]) in
            var score = max(MusicBrainzNormalization.tokenOverlap(trimmed, artist.name), MusicBrainzNormalization.editSimilarity(trimmed, artist.name) * 0.86)
            var fields = ["name"]
            if MusicBrainzNormalization.normalized(artist.name) == normalized { score += 0.35 }
            if artist.aliases?.contains(where: { MusicBrainzNormalization.normalized($0.name ?? "") == normalized }) == true {
                score += 0.24
                fields.append("alias")
            }
            if artist.type == "Group" || artist.type == "Person" { score += 0.03 }
            score += Double(min(artist.score ?? 0, 100)) / 1000
            return (artist, min(score, 1), fields)
        }.sorted { $0.1 > $1.1 }
        guard let best = scored.first, best.1 >= 0.58 else { return nil }
        let ambiguous = scored.count > 1 && scored[1].1 >= best.1 - 0.06 && scored[1].0.id != best.0.id
        if !ambiguous, let localID {
            await store.storeLink(MusicBrainzEntityLink(
                localID: localID,
                localKind: .artist,
                entityType: .artist,
                mbid: best.0.id,
                title: best.0.name,
                confidence: best.1,
                matchedFields: best.2,
                verifiedAt: Date(),
                ambiguous: ambiguous,
                schemaVersion: Self.linkSchemaVersion
            ))
        }
        return MusicBrainzArtistResolution(artist: best.0, confidence: best.1, ambiguous: ambiguous, matchedFields: best.2)
    }

    func resolveSong(_ song: Song, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzRecordingResolution? {
        if let existing = await store.link(localKind: .song, localID: song.videoId),
           existing.entityType == .recording,
           existing.schemaVersion == Self.linkSchemaVersion,
           Date().timeIntervalSince(existing.verifiedAt) < 30 * 86_400 {
            if let recording = try? await client.lookupRecording(existing.mbid, priority: priority),
               storedRecordingIsCompatible(recording, with: song) {
                return MusicBrainzRecordingResolution(recording: recording, confidence: existing.confidence, ambiguous: existing.ambiguous, matchedFields: existing.matchedFields)
            }
        }

        var parts = ["recording:\(MusicBrainzNormalization.luceneQuoted(song.title))"]
        if !song.artist.isEmpty { parts.append("artist:\(MusicBrainzNormalization.luceneQuoted(song.artist))") }
        var searchResults: [MusicBrainzRecording] = []
        if let albumName = song.albumName?.trimmingCharacters(in: .whitespacesAndNewlines), !albumName.isEmpty {
            let albumQuery = (parts + ["release:\(MusicBrainzNormalization.luceneQuoted(albumName))"]).joined(separator: " AND ")
            if let response = try? await client.search(.recording, query: albumQuery, payload: MusicBrainzRecording.self, limit: 25, priority: priority) {
                searchResults = response.results
            }
        }
        if searchResults.isEmpty {
            var strictParts = parts + ["status:official"]
            if song.durationMs > 0 {
                strictParts.append("qdur:\(song.durationMs / 2_000)")
            }
            if let response = try? await client.search(.recording, query: strictParts.joined(separator: " AND "), payload: MusicBrainzRecording.self, limit: 25, priority: priority) {
                searchResults = response.results
            }
        }
        if searchResults.isEmpty, song.durationMs > 0 {
            let officialQuery = (parts + ["status:official"]).joined(separator: " AND ")
            if let response = try? await client.search(.recording, query: officialQuery, payload: MusicBrainzRecording.self, limit: 25, priority: priority) {
                searchResults = response.results
            }
        }
        if searchResults.isEmpty {
            let response = try await client.search(.recording, query: parts.joined(separator: " AND "), payload: MusicBrainzRecording.self, limit: 25, priority: priority)
            searchResults = response.results
        }
        if searchResults.isEmpty, let fuzzyQuery = MusicBrainzNormalization.fuzzyLuceneQuery([song.title, song.artist].joined(separator: " ")),
           let response = try? await client.search(.recording, query: fuzzyQuery, payload: MusicBrainzRecording.self, limit: 25, priority: priority) {
            searchResults = response.results
        }
        let scored = searchResults.map { recording -> (MusicBrainzRecording, Double, [String]) in
            var score = max(MusicBrainzNormalization.tokenOverlap(song.title, recording.title), MusicBrainzNormalization.editSimilarity(song.title, recording.title) * 0.86) * 0.48
            var fields: [String] = []
            if MusicBrainzNormalization.normalized(song.title) == MusicBrainzNormalization.normalized(recording.title) {
                score += 0.24
                fields.append("title")
            }
            let artistScore = MusicBrainzNormalization.tokenOverlap(song.artist, recording.artistNames)
            score += artistScore * 0.2
            if artistScore > 0.65 { fields.append("artist") }
            let songMs = song.durationMs
            if songMs > 0, let length = recording.length, length > 0 {
                let difference = abs(Int64(length) - songMs)
                if difference <= 3_000 {
                    score += 0.16
                    fields.append("duration")
                } else if difference <= 8_000 {
                    score += 0.07
                    fields.append("duration")
                } else if difference > 30_000 {
                    score -= 0.18
                }
            }
            let localContext = MusicBrainzNormalization.normalized([song.title, song.albumName ?? ""].joined(separator: " "))
            if let releases = recording.releases, !releases.isEmpty {
                if let albumName = song.albumName {
                    let bestAlbumOverlap = releases.map { MusicBrainzNormalization.tokenOverlap($0.title, albumName) }.max() ?? 0
                    if bestAlbumOverlap > 0.72 {
                        score += 0.2
                        fields.append("release")
                    } else if bestAlbumOverlap > 0.4 {
                        score += 0.06
                        fields.append("release")
                    }
                }
                if releases.contains(where: { $0.releaseGroup?.primaryType?.lowercased() == "album" }) {
                    score += 0.05
                }
                if releases.contains(where: { $0.status?.lowercased() == "official" }) {
                    score += 0.04
                }
                if releases.contains(where: { $0.status?.lowercased() == "bootleg" }), !localContext.contains("bootleg") {
                    score -= 0.18
                }
                let releaseContext = MusicBrainzNormalization.normalized(releases.map { [$0.title, $0.disambiguation ?? ""].joined(separator: " ") }.joined(separator: " "))
                for marker in ["live", "bootleg", "demo"] where !localContext.contains(marker) {
                    if releaseContext.contains(marker) || MusicBrainzNormalization.normalized(recording.disambiguation ?? "").contains(marker) {
                        score -= 0.1
                        break
                    }
                }
            } else if let disambiguation = recording.disambiguation {
                let normalizedDisambiguation = MusicBrainzNormalization.normalized(disambiguation)
                for marker in ["live", "bootleg", "demo"] where !localContext.contains(marker) {
                    if normalizedDisambiguation.contains(marker) {
                        score -= 0.1
                        break
                    }
                }
            }
            score += Double(min(recording.score ?? 0, 100)) / 1200
            return (recording, max(0, min(score, 1)), fields)
        }.sorted { $0.1 > $1.1 }
        guard let best = scored.first, best.1 >= 0.62 else { return nil }
        let ambiguous = scored.count > 1 && scored[1].1 >= best.1 - 0.05 && scored[1].0.id != best.0.id
        if !ambiguous {
            await store.storeLink(MusicBrainzEntityLink(
                localID: song.videoId,
                localKind: .song,
                entityType: .recording,
                mbid: best.0.id,
                title: best.0.title,
                confidence: best.1,
                matchedFields: best.2,
                verifiedAt: Date(),
                ambiguous: ambiguous,
                schemaVersion: Self.linkSchemaVersion
            ))
        }
        return MusicBrainzRecordingResolution(recording: best.0, confidence: best.1, ambiguous: ambiguous, matchedFields: best.2)
    }


    private func storedRecordingIsCompatible(_ recording: MusicBrainzRecording, with song: Song) -> Bool {
        guard let albumName = song.albumName, !albumName.isEmpty else { return true }
        let overlaps = (recording.releases ?? []).map { MusicBrainzNormalization.tokenOverlap($0.title, albumName) }
        guard (overlaps.max() ?? 0) < 0.4 else { return true }
        let localContext = MusicBrainzNormalization.normalized([song.title, albumName].joined(separator: " "))
        let metadataContext = MusicBrainzNormalization.normalized(([recording.disambiguation ?? ""] + (recording.releases ?? []).map { [$0.title, $0.disambiguation ?? "", $0.status ?? ""].joined(separator: " ") }).joined(separator: " "))
        return !["live", "bootleg", "demo"].contains { marker in
            metadataContext.contains(marker) && !localContext.contains(marker)
        }
    }

    func resolveReleaseGroup(title: String, artist: String, localID: String? = nil, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzReleaseGroupResolution? {
        if let localID,
           let existing = await store.link(localKind: .album, localID: localID),
           existing.entityType == .releaseGroup,
           existing.schemaVersion == Self.linkSchemaVersion,
           Date().timeIntervalSince(existing.verifiedAt) < 30 * 86_400,
           let group = try? await client.lookupReleaseGroup(existing.mbid, priority: priority) {
            return MusicBrainzReleaseGroupResolution(releaseGroup: group, confidence: existing.confidence, ambiguous: existing.ambiguous, matchedFields: existing.matchedFields)
        }
        var parts = ["releasegroup:\(MusicBrainzNormalization.luceneQuoted(title))"]
        if !artist.isEmpty { parts.append("artist:\(MusicBrainzNormalization.luceneQuoted(artist))") }
        var response = try await client.search(.releaseGroup, query: parts.joined(separator: " AND "), payload: MusicBrainzReleaseGroup.self, limit: 10, priority: priority)
        if response.results.isEmpty, let fuzzyQuery = MusicBrainzNormalization.fuzzyLuceneQuery([title, artist].joined(separator: " ")) {
            response = try await client.search(.releaseGroup, query: fuzzyQuery, payload: MusicBrainzReleaseGroup.self, limit: 10, priority: priority)
        }
        let scored = response.results.map { group -> (MusicBrainzReleaseGroup, Double, [String]) in
            var score = max(MusicBrainzNormalization.tokenOverlap(title, group.title), MusicBrainzNormalization.editSimilarity(title, group.title) * 0.86) * 0.62
            var fields = ["title"]
            if MusicBrainzNormalization.normalized(title) == MusicBrainzNormalization.normalized(group.title) { score += 0.22 }
            let artistScore = MusicBrainzNormalization.tokenOverlap(artist, group.artistNames)
            score += artistScore * 0.22
            if artistScore > 0.65 { fields.append("artist") }
            score += Double(min(group.score ?? 0, 100)) / 1200
            return (group, min(score, 1), fields)
        }.sorted { $0.1 > $1.1 }
        guard let best = scored.first, best.1 >= 0.62 else { return nil }
        let ambiguous = scored.count > 1 && scored[1].1 >= best.1 - 0.05 && scored[1].0.id != best.0.id
        if !ambiguous, let localID {
            await store.storeLink(MusicBrainzEntityLink(
                localID: localID,
                localKind: .album,
                entityType: .releaseGroup,
                mbid: best.0.id,
                title: best.0.title,
                confidence: best.1,
                matchedFields: best.2,
                verifiedAt: Date(),
                ambiguous: ambiguous,
                schemaVersion: Self.linkSchemaVersion
            ))
        }
        return MusicBrainzReleaseGroupResolution(releaseGroup: best.0, confidence: best.1, ambiguous: ambiguous, matchedFields: best.2)
    }
}

struct MusicBrainzCatalogService: Sendable {
    var client: MusicBrainzAPIClient

    func artist(id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzArtist {
        try await client.lookupArtist(id, priority: priority)
    }

    func urlEntity(id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzURLEntity {
        try await client.lookupURL(id, priority: priority)
    }

    func discography(artistID: String, maximumPages: Int = 3, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> [MusicBrainzReleaseGroup] {
        var groups: [MusicBrainzReleaseGroup] = []
        var seen = Set<String>()
        for page in 0..<max(1, maximumPages) {
            try Task.checkCancellation()
            let response = try await client.browseReleaseGroups(artistID: artistID, limit: 100, offset: page * 100, priority: priority)
            for group in response.results where seen.insert(group.id).inserted {
                groups.append(group)
            }
            if response.results.count < 100 { break }
        }
        return groups.sorted { ($0.firstReleaseDate ?? MusicBrainzPartialDate(nil)) < ($1.firstReleaseDate ?? MusicBrainzPartialDate(nil)) }
    }

    func editions(releaseGroupID: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> [MusicBrainzRelease] {
        let response = try await client.browseReleases(releaseGroupID: releaseGroupID, limit: 100, priority: priority)
        return response.results.sorted { ($0.date ?? MusicBrainzPartialDate(nil)) < ($1.date ?? MusicBrainzPartialDate(nil)) }
    }

    func releaseGroup(id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzReleaseGroup {
        try await client.lookupReleaseGroup(id, priority: priority)
    }

    func release(id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzRelease {
        try await client.lookupRelease(id, priority: priority)
    }

    func area(id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzAreaDetail {
        try await client.lookupArea(id, priority: priority)
    }

    func place(id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzPlace {
        try await client.lookupPlace(id, priority: priority)
    }

    func event(id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzEvent {
        try await client.lookupEvent(id, priority: priority)
    }

    func instrument(id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzInstrument {
        try await client.lookupInstrument(id, priority: priority)
    }

    func series(id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzSeries {
        try await client.lookupSeries(id, priority: priority)
    }

    func recording(id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzRecording {
        try await client.lookupRecording(id, priority: priority)
    }

    func work(id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzWork {
        try await client.lookupWork(id, priority: priority)
    }

    func label(id: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> MusicBrainzLabel {
        try await client.lookupLabel(id, priority: priority)
    }

    func labelReleases(labelID: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> [MusicBrainzRelease] {
        let response = try await client.browseReleases(labelID: labelID, limit: 100, priority: priority)
        return response.results.sorted { ($0.date ?? MusicBrainzPartialDate(nil)) > ($1.date ?? MusicBrainzPartialDate(nil)) }
    }

    func recordings(forWorkID workID: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> [MusicBrainzRecording] {
        let response = try await client.browseRecordings(workID: workID, limit: 100, priority: priority)
        return response.results
    }
}

struct MusicBrainzArtworkService: Sendable {
    var client: MusicBrainzAPIClient

    func artwork(releaseID: String, priority: MusicBrainzRequestPriority = .visibleContent) async throws -> [MusicBrainzCoverArtImage] {
        let response = try await client.coverArt(releaseID: releaseID, priority: priority)
        return (response.images ?? []).filter { $0.approved != false && $0.image != nil }
    }

    func preferredFrontURL(releaseID: String, priority: MusicBrainzRequestPriority = .visibleContent) async -> URL? {
        guard let images = try? await artwork(releaseID: releaseID, priority: priority) else { return nil }
        let front = images.first(where: { $0.front == true }) ?? images.first
        guard let front else { return nil }
        let raw = front.thumbnails?._1200 ?? front.thumbnails?.large ?? front.thumbnails?._500 ?? front.image
        return MusicBrainzCoverArtImage.secureURLString(raw).flatMap(URL.init(string:))
    }

    func preferredFrontURL(releaseGroupID: String, priority: MusicBrainzRequestPriority = .visibleContent) async -> URL? {
        guard FeatureFlags.isEnabled(FeatureFlags.musicExtraIntents),
              let art = try? await client.coverArtReleaseGroup(releaseGroupID: releaseGroupID, priority: priority) else { return nil }
        let images = art.images ?? []
        let front = images.first(where: { $0.front == true }) ?? images.first
        guard let front else { return nil }
        let candidates = [front.thumbnails?._1200, front.thumbnails?.large, front.thumbnails?._500, front.image]
        guard let raw = candidates.compactMap({ $0 }).first else { return nil }
        return MusicBrainzCoverArtImage.secureURLString(raw).flatMap(URL.init(string:))
    }
}

struct MusicBrainzReleaseService: Sendable {
    var client: MusicBrainzAPIClient
    var catalog: MusicBrainzCatalogService
    var resolver: MusicBrainzEntityResolver
    var store: MusicBrainzStore

    func upcomingReleases(artistNames: [String], limit: Int = 40, priority: MusicBrainzRequestPriority = .visibleContent) async -> [MusicBrainzReleaseGroup] {
        guard !artistNames.isEmpty else { return [] }
        var results: [MusicBrainzReleaseGroup] = []
        var seen = Set<String>()
        let today = Calendar.current.startOfDay(for: Date())
        let wantedArtists = Set(artistNames.map(MusicBrainzNormalization.normalized).filter { !$0.isEmpty })
        var futureGroups: [MusicBrainzReleaseGroup] = []

        if let endDate = Calendar.current.date(byAdding: .year, value: 1, to: today) {
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = .current
            formatter.dateFormat = "yyyy-MM-dd"
            let rangeQuery = "firstreleasedate:[\(formatter.string(from: today)) TO \(formatter.string(from: endDate))]"
            if let response = try? await client.search(.releaseGroup, query: rangeQuery, payload: MusicBrainzReleaseGroup.self, limit: 100, priority: priority) {
                futureGroups = response.results.filter { group in
                    guard let date = group.firstReleaseDate?.date else { return false }
                    return date >= today
                }
            }
        }

        func add(_ group: MusicBrainzReleaseGroup) {
            guard group.firstReleaseDate?.precision != .unknown, seen.insert(group.id).inserted else { return }
            results.append(group)
        }

        for group in futureGroups {
            if !wantedArtists.isEmpty {
                let artists = Set((group.artistCredit ?? []).compactMap { $0.artist?.name }.map(MusicBrainzNormalization.normalized))
                guard !artists.isDisjoint(with: wantedArtists) else { continue }
            }
            add(group)
        }

        let represented = Set(results.flatMap { ($0.artistCredit ?? []).compactMap { $0.artist?.name } }.map(MusicBrainzNormalization.normalized))
        let fallbackArtists = artistNames.filter { !represented.contains(MusicBrainzNormalization.normalized($0)) }.prefix(3)
        for artistName in fallbackArtists {
            if Task.isCancelled || results.count >= limit { break }
            guard let resolution = try? await resolver.resolveArtist(name: artistName, priority: priority),
                  let groups = try? await catalog.discography(artistID: resolution.artist.id, maximumPages: 1, priority: priority) else { continue }
            for group in groups {
                guard let date = group.firstReleaseDate?.date, date >= today else { continue }
                add(group)
                if results.count >= limit { break }
            }
        }
        return results.sorted(by: releaseSort)
    }

    private func releaseSort(_ lhs: MusicBrainzReleaseGroup, _ rhs: MusicBrainzReleaseGroup) -> Bool {
        switch (lhs.firstReleaseDate?.date, rhs.firstReleaseDate?.date) {
        case let (l?, r?): return l < r
        case (nil, .some): return false
        case (.some, nil): return true
        default: return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    func releasePeriodEnded(_ date: MusicBrainzPartialDate, now: Date = Date()) -> Bool {
        guard let start = date.date else { return false }
        let calendar = Calendar(identifier: .gregorian)
        switch date.precision {
        case .day:
            return calendar.startOfDay(for: start) < calendar.startOfDay(for: now)
        case .month:
            guard let end = calendar.date(byAdding: .month, value: 1, to: start) else { return false }
            return end <= now
        case .year:
            guard let end = calendar.date(byAdding: .year, value: 1, to: start) else { return false }
            return end <= now
        case .unknown:
            return false
        }
    }

    func savedReleases() async -> [SavedMusicBrainzRelease] {
        await store.allSavedReleases()
    }

    func isSaved(releaseGroupID: String) async -> Bool {
        if await store.savedRelease(id: releaseGroupID) != nil { return true }
        return await store.allSavedReleases().contains { $0.releaseGroupID == releaseGroupID }
    }

    func save(releaseGroup: MusicBrainzReleaseGroup, artworkURL: String? = nil, reminder: Bool = true) async -> SavedMusicBrainzRelease {
        let release = SavedMusicBrainzRelease(releaseGroup: releaseGroup, artworkURL: artworkURL, reminderEnabled: reminder && releaseGroup.firstReleaseDate?.precision == .day)
        await store.storeSavedRelease(release)
        return release
    }

    func removeSaved(releaseGroupID: String) async {
        let saved = await store.allSavedReleases()
        for release in saved where release.releaseGroupID == releaseGroupID || release.id == releaseGroupID {
            await store.removeSavedRelease(id: release.id)
        }
    }

    func updateSavedRelease(_ release: SavedMusicBrainzRelease) async {
        await store.storeSavedRelease(release)
    }
}

struct MusicBrainzMetadataEnrichmentService: Sendable {
    var resolver: MusicBrainzEntityResolver
    var catalog: MusicBrainzCatalogService
    var store: MusicBrainzStore

    func enrich(song: Song, priority: MusicBrainzRequestPriority = .background) async -> MusicBrainzEnrichmentRecord? {
        guard FeatureFlags.isEnabled(FeatureFlags.musicExtraIntents) else { return nil }
        guard let resolution = try? await resolver.resolveSong(song, priority: priority), !resolution.ambiguous else { return nil }
        var fields: [String: String] = [:]
        var provenance: [MusicBrainzFieldProvenance] = []
        let now = Date()
        func put(_ field: String, _ value: String?, confidence: Double) {
            guard let value, !value.isEmpty else { return }
            fields[field] = value
            provenance.append(MusicBrainzFieldProvenance(field: field, source: "MusicBrainz", confidence: confidence, verifiedAt: now))
        }
        put("musicbrainz.recording.id", resolution.recording.id, confidence: resolution.confidence)
        put("musicbrainz.recording.title", resolution.recording.title, confidence: resolution.confidence)
        if let first = resolution.recording.firstReleaseDate, !first.isEmpty {
            put("musicbrainz.firstReleaseDate", first.rawValue, confidence: resolution.confidence)
        }
        if let isrc = resolution.recording.isrcs?.first {
            put("musicbrainz.isrc", isrc, confidence: resolution.confidence)
        }
        if let tags = resolution.recording.tags?.sorted(by: { ($0.count ?? 0) > ($1.count ?? 0) }).prefix(5).map(\.name), !tags.isEmpty {
            put("musicbrainz.tags", tags.joined(separator: ", "), confidence: resolution.confidence * 0.85)
        }
        if let relations = resolution.recording.relations {
            let credits = relations.compactMap { relation -> String? in
                guard let type = relation.type else { return nil }
                let target = relation.targetCredit ?? relation.artist?.name ?? relation.label?.name ?? relation.work?.title
                guard let target, !target.isEmpty else { return nil }
                return "\(target) (\(type))"
            }
            if !credits.isEmpty {
                put("musicbrainz.credits", Array(credits.prefix(6)).joined(separator: "; "), confidence: resolution.confidence * 0.8)
            }
        }
        let record = MusicBrainzEnrichmentRecord(
            id: "song:\(song.videoId)",
            entityLinkID: "song:\(song.videoId)",
            fields: fields,
            provenance: provenance,
            updatedAt: now
        )
        await store.storeEnrichment(record)
        return record
    }
}

struct MusicBrainzHistoryService: Sendable {
    var catalog: MusicBrainzCatalogService

    func anniversaries(in groups: [MusicBrainzReleaseGroup], on date: Date = Date()) -> [MusicBrainzReleaseGroup] {
        let calendar = Calendar(identifier: .gregorian)
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        return groups.filter { group in
            guard group.firstReleaseDate?.precision == .day,
                  let releaseDate = group.firstReleaseDate?.date else { return false }
            return calendar.component(.month, from: releaseDate) == month
                && calendar.component(.day, from: releaseDate) == day
                && calendar.component(.year, from: releaseDate) < calendar.component(.year, from: date)
        }
    }

    func releases(in groups: [MusicBrainzReleaseGroup], year: Int) -> [MusicBrainzReleaseGroup] {
        groups.filter { group in
            guard let date = group.firstReleaseDate?.date else { return false }
            return Calendar(identifier: .gregorian).component(.year, from: date) == year
        }
    }

    func timeline(for groups: [MusicBrainzReleaseGroup]) -> [(year: Int, groups: [MusicBrainzReleaseGroup])] {
        var buckets: [Int: [MusicBrainzReleaseGroup]] = [:]
        for group in groups {
            guard let date = group.firstReleaseDate?.date else { continue }
            let year = Calendar(identifier: .gregorian).component(.year, from: date)
            buckets[year, default: []].append(group)
        }
        return buckets.keys.sorted().map { ($0, buckets[$0] ?? []) }
    }
}

struct MusicBrainzDJContextProvider: Sendable {
    var store: MusicBrainzStore

    func facts(for songs: [Song], now: Date = Date()) async -> [String] {
        guard FeatureFlags.isEnabled(FeatureFlags.musicExtraIntents) else { return [] }
        var facts: [String] = []
        let saved = await store.allSavedReleases()
        let horizon = now.addingTimeInterval(120 * 86_400)
        let upcoming = saved.filter { release in
            guard let date = release.releaseDate.date else { return false }
            return date >= now && date <= horizon
        }.prefix(3)
        for release in upcoming {
            facts.append("Saved upcoming release: \(release.title) by \(release.artistName), dated \(release.releaseDate.displayText) in MusicBrainz")
        }

        let enrichments = await store.allEnrichments()
        var usedCredits = Set<String>()
        for song in songs.prefix(12) {
            guard let record = enrichments.first(where: { $0.id == "song:\(song.videoId)" }) else { continue }
            if let credits = record.fields["musicbrainz.credits"] {
                for credit in credits.components(separatedBy: "; ").prefix(2) where usedCredits.insert(credit).inserted {
                    facts.append("Verified credit for \(song.title): \(credit)")
                }
            }
            if facts.count >= 6 { return facts }
        }
        return facts
    }
}
