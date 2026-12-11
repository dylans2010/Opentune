import Foundation

struct SearchPersonalizationEngine: Sendable {
    static let libraryWeight = 0.1
    static let likedWeight = 0.12
    static let downloadedWeight = 0.06
    static let playCountWeight = 0.17
    static let recencyWeight = 0.1
    static let historyWeight = 0.1
    static let queryAffinityWeight = 0.25
    static let artistAffinityWeight = 0.1
    static let kindAffinityWeight = 0.05
    static let externalAffinityWeight = 0.18
    static let playCountSaturation = 50.0
    static let historySaturation = 5.0
    static let recencyWindow: TimeInterval = 30 * 24 * 3600

    init() {}

    func boost(for signals: SearchPersonalSignals, now: Date) -> Double {
        var value = 0.0
        if signals.isInLibrary { value += Self.libraryWeight }
        if signals.isLiked { value += Self.likedWeight }
        if signals.isDownloaded { value += Self.downloadedWeight }
        if signals.playCount > 0 {
            value += Self.playCountWeight * min(1, log1p(Double(signals.playCount)) / log1p(Self.playCountSaturation))
        }
        if let lastPlayed = signals.lastPlayedAt {
            let age = max(0, now.timeIntervalSince(lastPlayed))
            value += Self.recencyWeight * exp(-age / Self.recencyWindow)
        }
        if signals.historySelections > 0 {
            value += Self.historyWeight
                * min(1, log1p(Double(signals.historySelections)) / log1p(Self.historySaturation))
        }
        value += Self.queryAffinityWeight * min(1, max(0, signals.queryAffinity))
        value += Self.artistAffinityWeight * min(1, max(0, signals.artistAffinity))
        value += Self.kindAffinityWeight * min(1, max(0, signals.kindAffinity))
        value += Self.externalAffinityWeight * min(1, max(-1, signals.externalAffinity))
        return value.isFinite ? min(1, max(0, value)) : 0
    }
}

extension SearchPersonalSignals {
    static func merged(_ lhs: SearchPersonalSignals, _ rhs: SearchPersonalSignals) -> SearchPersonalSignals {
        var result = lhs
        result.isInLibrary = lhs.isInLibrary || rhs.isInLibrary
        result.isLiked = lhs.isLiked || rhs.isLiked
        result.isDownloaded = lhs.isDownloaded || rhs.isDownloaded
        result.playCount = max(lhs.playCount, rhs.playCount)
        result.historySelections = max(lhs.historySelections, rhs.historySelections)
        result.queryAffinity = max(lhs.queryAffinity, rhs.queryAffinity)
        result.artistAffinity = max(lhs.artistAffinity, rhs.artistAffinity)
        result.kindAffinity = max(lhs.kindAffinity, rhs.kindAffinity)
        if abs(rhs.externalAffinity) > abs(lhs.externalAffinity) { result.externalAffinity = rhs.externalAffinity }
        switch (lhs.lastPlayedAt, rhs.lastPlayedAt) {
        case let (a?, b?): result.lastPlayedAt = max(a, b)
        case let (nil, b?): result.lastPlayedAt = b
        default: break
        }
        return result
    }
}
