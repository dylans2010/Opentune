import Foundation
import OpenTuneCore

struct SearchCorroboration: Sendable {
    private var worksByArtistID: [String: Int] = [:]
    private var worksByArtistName: [String: Int] = [:]
    private var tracksByAlbumID: [String: Int] = [:]
    private var tracksByAlbumName: [String: Int] = [:]
    private var artistEntityNames: Set<String> = []

    init() {}

    init(candidates: [SearchCandidate], fields: [SearchCandidateFields]) {
        for (candidate, field) in zip(candidates, fields) {
            let kind = candidate.entity.kind
            if kind == .artist, !field.titleNorm.isEmpty {
                artistEntityNames.insert(field.titleNorm)
                artistEntityNames.insert(SearchScript.strippingArticle(field.titleNorm))
                continue
            }
            guard kind == .song || kind == .album else { continue }
            for component in field.artistComponents {
                worksByArtistName[component, default: 0] += 1
            }
            guard kind == .song else { continue }
            if let song = candidate.entity.song {
                if let artistID = song.artistId, !artistID.isEmpty {
                    worksByArtistID[artistID, default: 0] += 1
                }
                if let albumID = song.albumId, !albumID.isEmpty, field.baseTitle != field.albumNorm {
                    tracksByAlbumID[albumID, default: 0] += 1
                }
            }
            if !field.albumNorm.isEmpty, field.baseTitle != field.albumNorm {
                for component in field.artistComponents {
                    tracksByAlbumName[Self.albumKey(field.albumNorm, component), default: 0] += 1
                }
            }
        }
    }

    private static func albumKey(_ album: String, _ artist: String) -> String {
        album + "\u{1F}" + artist
    }

    static func independentSourceCount(_ candidate: SearchCandidate) -> Int {
        var count = 0
        if candidate.sources.contains(.library) || candidate.sources.contains(.downloads) { count += 1 }
        if candidate.sources.contains(.catalog) { count += 1 }
        if candidate.sources.contains(.radio) { count += 1 }
        return count
    }

    static func isInLibrary(_ candidate: SearchCandidate) -> Bool {
        candidate.signals.isInLibrary || candidate.sources.contains(.library) || candidate.sources.contains(.downloads)
    }

    func worksByIdentifier(for candidate: SearchCandidate) -> Int {
        let identifier = candidate.entity.providerIdentifier
        guard !identifier.isEmpty else { return 0 }
        switch candidate.entity.kind {
        case .artist: return worksByArtistID[identifier] ?? 0
        case .album: return tracksByAlbumID[identifier] ?? 0
        case .song, .playlist, .radioStation, .musicMetadata: return 0
        }
    }

    private func artistSupport(_ fields: SearchCandidateFields) -> Double {
        var hasEntity = false
        var works = 0
        for name in fields.creditedArtistKeys {
            if artistEntityNames.contains(name) { hasEntity = true }
            works = max(works, (worksByArtistName[name] ?? 0) - 1)
        }
        return (hasEntity ? 1.5 : 0) + min(1.5, 0.25 * Double(max(works, 0)))
    }

    func relatedWorks(for candidate: SearchCandidate, fields: SearchCandidateFields) -> Double {
        switch candidate.entity.kind {
        case .artist:
            let byID = worksByIdentifier(for: candidate)
            let byName = worksByArtistName[fields.titleNorm] ?? 0
            return Double(byID) * 0.75 + Double(byName) * 0.5
        case .album:
            var byName = 0
            for component in fields.artistComponents {
                byName = max(byName, tracksByAlbumName[Self.albumKey(fields.titleNorm, component)] ?? 0)
            }
            return Double(max(worksByIdentifier(for: candidate), byName)) + artistSupport(fields)
        case .song:
            return artistSupport(fields)
        case .playlist, .radioStation, .musicMetadata:
            return 0
        }
    }

    func evidence(for candidate: SearchCandidate, fields: SearchCandidateFields) -> Double {
        var value = min(4, relatedWorks(for: candidate, fields: fields))
        if candidate.providerMarkedTop { value += 3 }
        if Self.independentSourceCount(candidate) > 1 { value += 1 }
        if Self.isInLibrary(candidate) { value += 1 }
        if !candidate.entity.providerIdentifier.isEmpty { value += 0.5 }
        value += 4 * min(1, max(0, candidate.signals.queryAffinity))
        return value
    }

    func support(for candidate: SearchCandidate, fields: SearchCandidateFields) -> Double {
        min(1, evidence(for: candidate, fields: fields) / 9.5)
    }

    func isCorroborated(_ candidate: SearchCandidate, fields: SearchCandidateFields) -> Bool {
        if candidate.providerMarkedTop || Self.independentSourceCount(candidate) > 1 { return true }
        if candidate.entity.isLocalOnly, Self.isInLibrary(candidate) { return true }
        return relatedWorks(for: candidate, fields: fields) > 0
    }

    static func hasIdentity(_ entity: SearchEntity) -> Bool {
        guard !entity.providerIdentifier.isEmpty else { return false }
        switch (entity.kind, entity.payload) {
        case (.song, .song), (.artist, .browse), (.album, .browse), (.playlist, .browse), (.playlist, .localPlaylist),
             (.radioStation, .radio), (.musicMetadata, .musicBrainz):
            return true
        default:
            return false
        }
    }
}

struct SearchEntityResolution: Sendable {
    var kind: SearchEntityKind?
    var corroboration: SearchCorroboration
    var verifiedIndex: Int?
    var isExclusive: Bool
}
