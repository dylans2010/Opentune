import Foundation

/// Prepares recommendations before they are requested (launch, context
/// change) and keeps them only while they are still valid: a profile
/// revision, a model version or a context change invalidates the
/// prepared bundle. Predictions never play music on their own.
public actor PredictiveRecommendationSystem {
    public typealias Loader = @Sendable (RecommendationRequest) async -> RecommendationResultBundle

    private struct Entry {
        var bundle: RecommendationResultBundle
        var profileRevision: Int
        var modelVersion: Int
        var contextKey: String
        var exclusions: Set<String>
        var preparedAt: Date
    }

    private let loader: Loader
    private var entries: [RecommendationConsumer: Entry] = [:]

    public init(loader: @escaping Loader) {
        self.loader = loader
    }

    private func contextKey(_ context: RecommendationContextSnapshot) -> String {
        let hour = Calendar.current.component(.hour, from: context.date)
        return "\(context.source.rawValue)|\(hour)|\(context.isOffline ? 1 : 0)|\(context.seedItemID ?? "-")"
    }

    /// Prepares bundles for the given consumers. Failures leave the
    /// previous entry untouched rather than storing an empty bundle as a
    /// prediction.
    public func prepare(
        consumers: [RecommendationConsumer],
        context: RecommendationContextSnapshot,
        profileRevision: Int,
        modelVersion: Int,
        excluded: Set<String> = []
    ) async {
        for consumer in consumers {
            let request = RecommendationRequest(
                consumer: consumer,
                context: context,
                excludedItemIDs: excluded
            )
            let bundle = await loader(request)
            guard !bundle.isEmpty else {
                entries.removeValue(forKey: consumer)
                continue
            }
            entries[consumer] = Entry(
                bundle: bundle,
                profileRevision: profileRevision,
                modelVersion: modelVersion,
                contextKey: contextKey(context),
                exclusions: excluded,
                preparedAt: Date()
            )
        }
    }

    /// A prepared bundle, only when it is still valid for the current
    /// profile, model, context and exclusion set. It is then reported as
    /// displayed by the caller, exactly like a served cached bundle.
    public func bundle(
        for consumer: RecommendationConsumer,
        context: RecommendationContextSnapshot,
        profileRevision: Int,
        modelVersion: Int,
        exclusions: Set<String> = [],
        now: Date = Date()
    ) -> RecommendationResultBundle? {
        guard let entry = entries[consumer] else { return nil }
        guard entry.profileRevision == profileRevision,
              entry.modelVersion == modelVersion,
              entry.contextKey == contextKey(context),
              entry.exclusions == exclusions,
              now.timeIntervalSince(entry.preparedAt) < 30 * 60
        else {
            entries.removeValue(forKey: consumer)
            return nil
        }
        return entry.bundle
    }

    public func invalidate(consumer: RecommendationConsumer? = nil) {
        if let consumer {
            entries.removeValue(forKey: consumer)
        } else {
            entries.removeAll()
        }
    }

    public var preparedConsumers: [RecommendationConsumer] { Array(entries.keys) }
}
