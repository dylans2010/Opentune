import Foundation
import OpenTuneCore

struct SearchRecordingIdentity: Sendable {
    static let durationToleranceMs: Int64 = 3_000

    let bucketKey: String?
    let isrc: String?
    var durationMs: Int64
    var album: String
    let providerIdentifier: String
    let isLocal: Bool

    init(entity: SearchEntity) {
        let signature = SearchVersionParser.signature(for: entity.title)
        let components = SearchText.artistComponents(entity.artistName)
        let primary = components.count > 1 ? components[1] : components.first ?? ""
        if signature.baseTitle.isEmpty || primary.isEmpty {
            bucketKey = nil
        } else {
            let tags = signature.tags.sorted().joined(separator: ",")
            bucketKey = [signature.baseTitle, tags, entity.isExplicit ? "e" : "c", primary].joined(separator: "\u{1F}")
        }
        let code = (entity.isrc ?? "").uppercased().filter { $0.isLetter || $0.isNumber }
        isrc = code.isEmpty ? nil : code
        durationMs = entity.durationMs
        album = SearchText.normalizedKey(entity.albumName ?? "")
        providerIdentifier = entity.providerIdentifier
        isLocal = entity.song?.isLocalTrack ?? false
    }

    func isSameRecording(as other: SearchRecordingIdentity) -> Bool {
        if let isrc, let otherISRC = other.isrc { return isrc == otherISRC }
        if isLocal && other.isLocal { return false }
        let durationsKnown = durationMs > 0 && other.durationMs > 0
        let durationsAgree = durationsKnown && abs(durationMs - other.durationMs) <= Self.durationToleranceMs
        if isLocal != other.isLocal || durationsKnown { return durationsAgree }
        if !album.isEmpty, album == other.album { return true }
        return !providerIdentifier.isEmpty && providerIdentifier == other.providerIdentifier
    }

    mutating func absorb(_ other: SearchRecordingIdentity) {
        if durationMs <= 0 { durationMs = other.durationMs }
        if album.isEmpty { album = other.album }
    }
}

struct SearchAlbumIdentity: Sendable {
    let key: String?
    let isLibraryCopy: Bool

    init(candidate: SearchCandidate) {
        let entity = candidate.entity
        let title = SearchText.normalizedKey(entity.title)
        let artist = SearchText.artistComponents(entity.artistName).first ?? ""
        if let year = entity.releaseYear, !title.isEmpty, !artist.isEmpty {
            key = [title, artist, String(year), entity.isExplicit ? "e" : "c"].joined(separator: "\u{1F}")
        } else {
            key = nil
        }
        isLibraryCopy = candidate.sources.contains(.library) || candidate.sources.contains(.downloads)
            || candidate.signals.isInLibrary
    }
}
