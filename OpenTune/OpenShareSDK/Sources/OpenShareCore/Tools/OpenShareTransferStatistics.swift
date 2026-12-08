import Foundation

/// Totals over finished transfers, counted from history records only.
public struct OpenShareTransferStatistics: Hashable, Sendable {
    public struct ProviderShare: Hashable, Sendable, Identifiable {
        public var provider: OpenShareProviderID
        public var transfers: Int
        public var songs: Int
        public var id: String { provider.rawValue }
    }

    public struct Month: Hashable, Sendable, Identifiable {
        public var start: Date
        public var songs: Int
        public var id: Date { start }
    }

    public var transfers: Int
    public var completed: Int
    public var songsRequested: Int
    public var songsTransferred: Int
    public var songsMissing: Int
    public var providers: [ProviderShare]
    public var months: [Month]
    public var largest: OpenShareHistoryEntry?
    public var mostRecent: OpenShareHistoryEntry?

    public var matchRate: Double? {
        songsRequested == 0 ? nil : Double(songsTransferred) / Double(songsRequested)
    }

    public init(history: [OpenShareHistoryEntry], calendar: Calendar = .current) {
        transfers = history.count
        completed = history.filter { $0.outcome == .completed || $0.outcome == .completedWithErrors }.count
        songsRequested = history.reduce(0) { $0 + $1.totalTracks }
        songsTransferred = history.reduce(0) { $0 + $1.transferredTracks }
        songsMissing = history.reduce(0) { $0 + $1.failedTracks }
        var byProvider: [OpenShareProviderID: (Int, Int)] = [:]
        var byMonth: [Date: Int] = [:]
        for entry in history {
            byProvider[entry.sourceProvider, default: (0, 0)].0 += 1
            byProvider[entry.sourceProvider, default: (0, 0)].1 += entry.transferredTracks
            if let start = calendar.dateInterval(of: .month, for: entry.completedAt)?.start {
                byMonth[start, default: 0] += entry.transferredTracks
            }
        }
        providers = byProvider.map { ProviderShare(provider: $0.key, transfers: $0.value.0, songs: $0.value.1) }
            .sorted { $0.songs != $1.songs ? $0.songs > $1.songs : $0.provider.rawValue < $1.provider.rawValue }
        months = byMonth.map { Month(start: $0.key, songs: $0.value) }.sorted { $0.start < $1.start }
        largest = history.max { $0.transferredTracks < $1.transferredTracks }
        mostRecent = history.max { $0.completedAt < $1.completedAt }
    }
}
