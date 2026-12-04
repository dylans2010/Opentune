import Foundation

/// Learns how preference varies with the listening situation. Only
/// music-related context that the app explicitly reports is used (the
/// playback source and offline state); no location, contacts, health data
/// or unrelated personal information is ever requested or inferred.
public enum ContextualIntelligenceSystem {
    /// "source|hourBand" — the context key used by the affinity table.
    public static func contextKey(
        source: ListeningSource,
        date: Date,
        calendar: Calendar = .current
    ) -> String {
        let hour = calendar.component(.hour, from: date)
        let band: String
        switch hour {
        case 5..<12: band = "morning"
        case 12..<17: band = "afternoon"
        case 17..<21: band = "evening"
        default: band = "lateNight"
        }
        return "\(source.rawValue)|\(band)"
    }

    public static func record(
        event: ListeningEvent,
        in profile: inout UserMusicProfile,
        calendar: Calendar = .current
    ) {
        guard event.item.isTrack else { return }
        let key = contextKey(source: event.source, date: event.occurredAt, calendar: calendar)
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

    /// Explicit offline state is a hard filter, not a preference signal:
    /// an offline session can only be served downloaded catalog items.
    public static func allows(_ item: MusicItem, in context: RecommendationContextSnapshot) -> Bool {
        if context.isOffline || context.source == .offline {
            return item.isDownloaded
        }
        return true
    }
}
