import Foundation

/// Learns how preference differs by time of day. Nothing is assumed
/// in advance: a preference only exists when this user actually listened
/// that way at that hour often enough. Timezone changes are safe because
/// the hour comes from the date's own `Calendar`, not from a stored
/// offset.
public enum TemporalIntelligenceEngine {
    public static func hourKey(for date: Date, calendar: Calendar = .current) -> String {
        String(calendar.component(.hour, from: date))
    }

    /// Records the event in the per-hour table. Only positive evidence
    /// moves the table: a skipped song at 23:00 says little about what
    /// this user wants at 23:00 overall.
    public static func record(
        event: ListeningEvent,
        in profile: inout UserMusicProfile,
        calendar: Calendar = .current
    ) {
        guard event.item.isTrack else { return }
        let signals = BehaviorSignalExtractor.signals(for: event)
            .filter { $0.scope == .artist || $0.scope == .genre }
        guard !signals.isEmpty else { return }

        let key = hourKey(for: event.occurredAt, calendar: calendar)
        var table = profile.hours[key] ?? AffinityTable(halfLife: 60 * 86_400)
        for signal in signals where signal.target > 0 && signal.key.isEmpty == false {
            table.observe(
                key: "\(signal.scope.rawValue):\(signal.key)",
                target: signal.target,
                weight: signal.weight,
                at: event.occurredAt,
                capacity: 256
            )
        }
        profile.hours[key] = table
        if profile.hours.count > 24 {
            profile.hours = profile.hours.filter { Int($0.key) != nil }
        }
    }

    /// How much this user likes `scope.key` at the exact hour of `date`,
    /// in [-1, 1], with 0 meaning "no learned temporal preference".
    public static func hourAffinity(
        scope: BehaviorScope,
        key: String,
        at date: Date,
        profile: UserMusicProfile,
        calendar: Calendar = .current
    ) -> Double {
        guard !key.isEmpty else { return 0 }
        let hour = hourKey(for: date, calendar: calendar)
        guard let table = profile.hours[hour] else { return 0 }
        let entry = "\(scope.rawValue):\(key)"
        guard table.confidence(for: entry, at: date) > 0.1 else { return 0 }
        return table.value(for: entry, at: date)
    }

    /// How much this user likes `scope.key` at this hour, in [-1, 1],
    /// with 0 meaning "no learned temporal preference".
    public static func affinity(
        scope: BehaviorScope,
        key: String,
        at date: Date,
        profile: UserMusicProfile,
        calendar: Calendar = .current
    ) -> Double {
        hourAffinity(scope: scope, key: key, at: date, profile: profile, calendar: calendar)
    }

    /// Recency-weighted hour affinity across the last few hours: taste at
    /// 21:00 also informs 22:00, but with less weight.
    public static func neighbourAffinity(
        scope: BehaviorScope,
        key: String,
        at date: Date,
        profile: UserMusicProfile,
        calendar: Calendar = .current
    ) -> Double {
        let hour = calendar.component(.hour, from: date)
        var weighted: [(value: Double, weight: Double)] = []
        for offset in -2...2 {
            let neighbour = ((hour + offset) % 24 + 24) % 24
            guard let table = profile.hours[String(neighbour)] else { continue }
            let entryKey = "\(scope.rawValue):\(key)"
            guard table.confidence(for: entryKey, at: date) > 0.1 else { continue }
            let weight = exp(-Double(abs(offset)) / 1.5)
            weighted.append((table.value(for: entryKey, at: date), weight))
        }
        return AffinityMath.weightedMean(weighted) ?? 0
    }

    /// The hour band with the strongest learned evidence, if any. Bands
    /// are the same four the contextual system uses; an hour key is
    /// never returned as a band.
    public static func dominantBand(
        profile: UserMusicProfile,
        now: Date = Date()
    ) -> String? {
        var totals: [String: Double] = [:]
        var counts: [String: Int] = [:]
        for (hourKey, table) in profile.hours {
            guard let hour = Int(hourKey), (0..<24).contains(hour) else { continue }
            let band = ContextualIntelligenceSystem.band(hour: hour)
            for entry in table.entries {
                let confidence = AffinityMath.confidence(
                    observations: Double(entry.value.observations),
                    mass: 6
                )
                guard confidence > 0.05 else { continue }
                let value = table.value(for: entry.key, at: now)
                guard value.isFinite, abs(value) > 0.01 else { continue }
                totals[band, default: 0] += abs(value) * confidence
                counts[band, default: 0] += 1
            }
        }
        return totals
            .filter { $0.value > 0 && (counts[$0.key] ?? 0) > 0 }
            .max {
                if $0.value != $1.value { return $0.value < $1.value }
                return $0.key > $1.key
            }?
            .key
    }
}
