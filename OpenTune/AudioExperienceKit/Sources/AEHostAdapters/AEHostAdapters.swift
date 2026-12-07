import Foundation
import AEFoundation
import AEOptimization
import AEPersistence

// MARK: - Integration container

/// Wires the host adapters together from one configuration.
///
/// Every member is optional except the read-only summary index, so a host can adopt the SDK in
/// stages and never receives a capability it did not actually provide.
public struct AEHostIntegration: Sendable {
    public let summaries: AEIntelligenceSummaryIndex
    public let recommendations: AERecommendationFeatureAdapter
    public let intelligentShuffle: AEIntelligentShuffleAdapter
    public let musicMemory: AEMusicMemoryAdapter
    public let playback: AEPlaybackBridge?
    public let downloads: AEDownloadOptimizationHook?
    public let backgroundUpdates: AEBackgroundUpdateAdapter
    public let deviceSync: AEDeviceSyncAdapter?
    public let liveRadio: AELiveRadioAdapter
    public let recipes: AEOpenShareRecipeAdapter
    public let sing: AESingStemAdapter

    public init(
        playbackHost: (any AEPlaybackHosting)? = nil,
        hostBridge: (any AEHostBridge)? = nil,
        separator: (any AESourceSeparatorProvider)? = nil,
        optimizationEngine: AEOptimizationEngine? = nil,
        configuration: AEConfiguration = .default,
        persistence: AEPersistenceStore? = nil,
        backgroundScheduler: (any AEBackgroundTaskScheduling)? = nil,
        liveRadioProcessor: (any AELiveRadioProcessing)? = nil
    ) {
        let index = AEIntelligenceSummaryIndex()
        summaries = index
        recommendations = AERecommendationFeatureAdapter(index: index)
        intelligentShuffle = AEIntelligentShuffleAdapter(index: index)
        musicMemory = AEMusicMemoryAdapter(index: index)
        if let playbackHost, let hostBridge {
            playback = AEPlaybackBridge(host: playbackHost, hostBridge: hostBridge)
        } else {
            playback = nil
        }
        if let hostBridge {
            downloads = AEDownloadOptimizationHook(
                engine: optimizationEngine ?? AEOptimizationEngine(),
                configuration: configuration,
                hostBridge: hostBridge
            )
        } else {
            downloads = nil
        }
        backgroundUpdates = AEBackgroundUpdateAdapter(scheduler: backgroundScheduler)
        deviceSync = persistence.map { AEDeviceSyncAdapter(store: $0) }
        liveRadio = AELiveRadioAdapter(processor: liveRadioProcessor)
        recipes = AEOpenShareRecipeAdapter()
        sing = AESingStemAdapter(provider: separator)
    }

    /// Starts playback telemetry forwarding when a playback host is present.
    public func start() async {
        await playback?.startForwarding()
    }

    public func shutdown() async {
        await playback?.shutdown()
    }
}
