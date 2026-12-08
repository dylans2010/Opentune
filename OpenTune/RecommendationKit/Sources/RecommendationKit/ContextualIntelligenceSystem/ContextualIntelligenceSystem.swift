import Foundation

public enum ContextualIntelligenceSystem {
    public static func band(hour: Int) -> String {
        switch ((hour % 24) + 24) % 24 {
        case 5..<12: return "morning"
        case 12..<17: return "afternoon"
        case 17..<22: return "evening"
        default: return "lateNight"
        }
    }

    public static func dayKind(for date: Date, calendar: Calendar = .current) -> String {
        let weekday = calendar.component(.weekday, from: date)
        return weekday == 1 || weekday == 7 ? "weekend" : "weekday"
    }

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

    public static func allows(_ item: MusicItem, in context: RecommendationContextSnapshot) -> Bool {
        if context.isOffline || context.source == .offline {
            return item.isDownloaded
        }
        return true
    }
}
