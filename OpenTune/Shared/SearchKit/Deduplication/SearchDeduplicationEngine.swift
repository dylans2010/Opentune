import Foundation
import OpenTuneCore

struct SearchDeduplicationEngine: Sendable {
    private let merger = SearchCandidateMerger()

    init() {}

    func deduplicate(_ candidates: [SearchCandidate]) -> (unique: [SearchCandidate], removedCount: Int) {
        guard candidates.count > 1 else { return (candidates, 0) }
        var unique: [SearchCandidate] = []
        unique.reserveCapacity(candidates.count)
        var recordings: [Int: SearchRecordingIdentity] = [:]
        var albums: [Int: SearchAlbumIdentity] = [:]
        var indexByID: [String: Int] = [:]
        var indexByProvider: [String: Int] = [:]
        var indexByISRC: [String: Int] = [:]
        var indicesByRecording: [String: [Int]] = [:]
        var indicesByAlbum: [String: [Int]] = [:]
        var removed = 0

        for (offset, candidate) in candidates.enumerated() {
            if offset & 127 == 127, Task.isCancelled { return (candidates, 0) }
            let entity = candidate.entity
            var target = indexByID[candidate.id]
            var recording: SearchRecordingIdentity?
            var album: SearchAlbumIdentity?
            let providerKey = Self.providerKey(for: entity)

            switch entity.kind {
            case .song:
                let identity = SearchRecordingIdentity(entity: entity)
                recording = identity
                if target == nil, let isrc = identity.isrc { target = indexByISRC[isrc] }
                if target == nil, let key = identity.bucketKey, let bucket = indicesByRecording[key] {
                    target = bucket.first { index in
                        recordings[index].map { $0.isSameRecording(as: identity) } ?? false
                    }
                }
            case .album:
                let identity = SearchAlbumIdentity(candidate: candidate)
                album = identity
                if target == nil, let providerKey { target = indexByProvider[providerKey] }
                if target == nil, let key = identity.key, let bucket = indicesByAlbum[key] {
                    target = bucket.first { index in
                        albums[index].map { $0.isLibraryCopy != identity.isLibraryCopy } ?? false
                    }
                }
            case .artist, .playlist, .radioStation, .musicMetadata:
                if target == nil, let providerKey { target = indexByProvider[providerKey] }
            }

            if let target {
                unique[target] = merger.merge(unique[target], candidate)
                removed += 1
                indexByID[candidate.id] = target
                if let recording {
                    if recordings[target] != nil { recordings[target]?.absorb(recording) }
                    if let isrc = recording.isrc, indexByISRC[isrc] == nil { indexByISRC[isrc] = target }
                }
                continue
            }

            let index = unique.count
            unique.append(candidate)
            indexByID[candidate.id] = index
            if let recording {
                recordings[index] = recording
                if let isrc = recording.isrc { indexByISRC[isrc] = index }
                if let key = recording.bucketKey { indicesByRecording[key, default: []].append(index) }
            } else if let providerKey {
                indexByProvider[providerKey] = index
            }
            if let album {
                albums[index] = album
                if let key = album.key { indicesByAlbum[key, default: []].append(index) }
            }
        }
        return (unique, removed)
    }

    private static func providerKey(for entity: SearchEntity) -> String? {
        guard entity.kind != .song, !entity.providerIdentifier.isEmpty else { return nil }
        let origin: String
        switch entity.payload {
        case .localPlaylist: origin = "local"
        case .radio: origin = "radio"
        case .browse, .song: origin = "catalog"
        case .musicBrainz: origin = "musicbrainz"
        }
        return [entity.kind.rawValue, origin, entity.providerIdentifier].joined(separator: "\u{1F}")
    }
}
