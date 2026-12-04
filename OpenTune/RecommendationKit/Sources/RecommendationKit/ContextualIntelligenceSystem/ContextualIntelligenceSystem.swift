import Foundation

/// Learns how preference varies with the listening situation. Only
/// music-related context that the app explicitly reports is used (the
/// playback source, the weekday/weekend split and offline state); no
/// location, contacts, health data or unrelated personal information is
/// ever requested or inferred.
public enum ContextualIntelligenceSystem {
    /// The hour band a clock hour belongs to. Shared with the temporal
    /// engine so both systems agree on what "evening" means.
    public static func band(hour: Int) -> String {
        switch ((hour % 24) + 24) % 24 {
        case 5..<12: return "morning"
        case 12..<17: return "afternoon"
        case 17..<22: return "evening"
        default: return "lateNight"
        }
    }

    /// "weekday" or "weekend" for `date`, from the user's own calendar.
    public static func dayKind(for date: Date, calendar: Calendar = .current) -> String {
        let weekday = calendar.component(.weekday, from: date)
        return weekday == 1 || weekday == 7 ? "weekend" : "weekday"
    }

    /// "source|hourBand" — the context key used by the affinity table.
    public static func contextKey(
        source: ListeningSource,
        date: Date,
        calendar: Calendar = .current
    ) -> String {
        let hour = calendar.component(.hour, from: date)
        return "\(source.rawValue)|\(band(hour: hour))"
    }

    public static func record(
        event: ListeningEvent,
        in profile: inout UserMusicProfile,
        calendar: Calendar = .current
    ) {
        guard event.item.isTrack else { return }
        let key = contextKey(source: event.source, date: event.occurredAt, calendar: calendar)
        let day = dayKind(for: event.occurredAt, calendar: calendar)
        let signals = BehaviorSignalExtractor.signals(for: event)
            .filter { $0.scope == .artist || $0.scope == .genre }
        for signal in signals where signal.key.isEmpty == false {
            var table = profile.contexts
            table.observe(
                key: "\(key)|\(signal.scope.rawValue)|\(signal.key)",
                target: signal.target,
                weight: signal.weight * 0.8,
                at: event.occurredAt,
                capacity: 2_048
            )
            table.observe(
                key: "day|\(day)|\(signal.scope.rawValue)|\(signal.key)",
                target: signal.target,
                weight: signal.weight * 0.8,
                at: event.occurredAt,
                capacity: 2_048
            )
            profile.contexts = table
        }
    }

    /// How relevant `scope.key` is in the current context, in [-1, 1].
    public static func relevance(
        scope: BehaviorScope,
        key: String,
        context: RecommendationContextSnapshot,
        profile: UserMusicProfile,
        calendar: Calendar = .current
    ) -> Double {
        guard !key.isEmpty else { return 0 }
        let keyPrefix = contextKey(source: context.source, date: context.date, calendar: calendar)
        let entry = "\(keyPrefix)|\(scope.rawValue)|\(key)"
        let confidence = profile.contexts.confidence(for: entry, at: context.date)
        guard confidence > 0.1 else { return 0 }
        return profile.contexts.value(for: entry, at: context.date)
    }

    /// Learned preference for `scope.key` on weekdays versus weekends,
    /// in [-1, 1]. 0 means the user's behaviour shows no day-of-week
    /// difference yet, not that there is none.
    public static func dayKindRelevance(
        scope: BehaviorScope,
        key: String,
        at date: Date,
        profile: UserMusicProfile,
        calendar: Calendar = .current
    ) -> Double {
        guard !key.isEmpty else { return 0 }
        let entry = "day|\(dayKind(for: date, calendar: calendar))|\(scope.rawValue)|\(key)"
        guard profile.contexts.confidence(for: entry, at: date) > 0.1 else { return 0 }
        return profile.contexts.value(for: entry, at: date)
    }

    /// Explicit offline state is a hard filter, not a preference signal:
    /// an offline session can only be served downloaded catalog items.
    public static func allows(_ item: MusicItem, in context: RecommendationContextSnapshot) -> Bool {
        if context.isOffline || context.source == .offline {
            return item.isDownloaded
        }
        return true
    }
}
