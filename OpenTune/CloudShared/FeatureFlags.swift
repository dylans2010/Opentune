import Foundation
import Observation
import os

enum FeatureDevelopmentPhase: String, CaseIterable, Sendable {
    case internalPhase = "Internal"
    case beta = "Beta"
    case production = "Production"
}

enum FeatureSupportedPlatform: String, CaseIterable, Sendable {
    case iOS = "iOS"
    case macOS = "macOS"
    case both = "Both"

    var supportsCurrentPlatform: Bool {
        switch self {
        case .both:
            return true
        case .iOS:
            #if os(iOS)
            return true
            #else
            return false
            #endif
        case .macOS:
            #if os(macOS)
            return true
            #else
            return false
            #endif
        }
    }
}

struct FeatureFlag: Sendable, Equatable {
    let identifier: String
    let isEnabled: Bool
    let developmentPhase: FeatureDevelopmentPhase
    let supportedPlatform: FeatureSupportedPlatform
}

/// Read-only snapshot of one flag's layered configuration for inspection UIs:
/// bundled default, server value and the local override that produce the
/// effective runtime value.
/// Sendable wrapper for plist-scalar override values so the locked runtime
/// state stays conformant under Swift 6.
enum FFOverrideValue: Sendable, Equatable {
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case date(Date)
    case data(Data)

    init?(_ value: Any) {
        switch value {
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else if let int = Int64(exactly: number) {
                self = .int(int)
            } else {
                self = .double(number.doubleValue)
            }
        case let string as String:
            self = .string(string)
        case let date as Date:
            self = .date(date)
        case let data as Data:
            self = .data(data)
        default:
            return nil
        }
    }

    var anyValue: Any {
        switch self {
        case .bool(let value): return value
        case .int(let value): return value
        case .double(let value): return value
        case .string(let value): return value
        case .date(let value): return value
        case .data(let value): return value
        }
    }
}

struct FeatureFlagInspection: Sendable, Equatable {
    let identifier: String
    let effectiveIsEnabled: Bool
    let serverIsEnabled: Bool?
    let bundledIsEnabled: Bool?
    let isLocallyOverridden: Bool
    let developmentPhase: FeatureDevelopmentPhase
    let supportedPlatform: FeatureSupportedPlatform
    /// Whether the owning subsystem reacts to `.featureFlagsDidChange` — flags
    /// not in this set take effect on the next launch.
    let appliesAtRuntime: Bool
}

enum FeatureFlags {
    static let app = "com.Listenify.App.isEnabled"
    static let onboarding = "com.Listenify.Onboarding.isEnabled"
    static let home = "com.Listenify.Home.isEnabled"
    static let search = "com.Listenify.Search.isEnabled"
    static let library = "com.Listenify.Library.isEnabled"
    static let player = "com.Listenify.Player.isEnabled"
    static let queue = "com.Listenify.Queue.isEnabled"
    static let lyrics = "com.Listenify.Lyrics.isEnabled"
    static let explainLyrics = "com.Listenify.ExplainLyrics.isEnabled"
    static let artworkDescribe = "com.Listenify.ArtworkDescribe.isEnabled"
    static let settings = "com.Listenify.Settings.isEnabled"
    static let deepLinks = "com.Listenify.DeepLinks.isEnabled"
    static let appIntents = "com.Listenify.AppIntents.isEnabled"
    static let systemControls = "com.Listenify.SystemControls.isEnabled"
    static let spotlightIndex = "com.Listenify.SpotlightIndex.isEnabled"
    static let widgets = "com.Listenify.Widgets.isEnabled"
    static let shareExtension = "com.Listenify.ShareExtension.isEnabled"
    static let feedback = "com.Listenify.Feedback.isEnabled"
    static let updateChecker = "com.Listenify.UpdateChecker.isEnabled"
    static let playbackEngine = "com.Listenify.PlaybackEngine.isEnabled"
    static let playbackSpeed = "com.Listenify.PlaybackSpeed.isEnabled"
    static let sleepTimer = "com.Listenify.SleepTimer.isEnabled"
    static let sectionRepeat = "com.Listenify.SectionRepeat.isEnabled"
    static let downloads = "com.Listenify.Downloads.isEnabled"
    static let playlists = "com.Listenify.Playlists.isEnabled"
    static let likedSongs = "com.Listenify.LikedSongs.isEnabled"
    static let audioEffects = "com.Listenify.AudioEffects.isEnabled"
    static let transitions = "com.Listenify.Transitions.isEnabled"
    static let musicHaptics = "com.Listenify.MusicHaptics.isEnabled"
    static let sing = "com.Listenify.Sing.isEnabled"
    static let vocalSeparation = "com.Listenify.VocalSeparation.isEnabled"
    static let carNowPlaying = "com.Listenify.CarNowPlaying.isEnabled"
    static let radio = "com.Listenify.Radio.isEnabled"
    static let intelligentDownloads = "com.Listenify.IntelligentDownloads.isEnabled"
    static let offlineMix = "com.Listenify.OfflineMix.isEnabled"
    static let motionArtwork = "com.Listenify.MotionArtwork.isEnabled"
    static let recommendations = "com.Listenify.Recommendations.isEnabled"
    static let predictiveHome = "com.Listenify.PredictiveHome.isEnabled"
    static let musicMemory = "com.Listenify.MusicMemory.isEnabled"
    static let smartShuffle = "com.Listenify.SmartShuffle.isEnabled"
    static let dj = "com.Listenify.DJ.isEnabled"
    static let djVoice = "com.Listenify.DJVoice.isEnabled"
    static let moodStations = "com.Listenify.MoodStations.isEnabled"
    static let rediscover = "com.Listenify.Rediscover.isEnabled"
    static let generatePlaylist = "com.Listenify.GeneratePlaylist.isEnabled"
    static let playlistSuggestions = "com.Listenify.PlaylistSuggestions.isEnabled"
    static let listeningStatistics = "com.Listenify.ListeningStatistics.isEnabled"
    static let backupRestore = "com.Listenify.BackupRestore.isEnabled"
    static let storageManagement = "com.Listenify.StorageManagement.isEnabled"
    static let concerts = "com.Listenify.Concerts.isEnabled"
    static let socialFeatures = "com.Listenify.SocialFeatures.isEnabled"
    static let audioExperienceService = "com.Listenify.AudioExperienceService.isEnabled"
    static let socialMessages = "com.Listenify.SocialMessages.isEnabled"
    static let socialFriends = "com.Listenify.SocialFriends.isEnabled"
    static let socialSharedPlaylists = "com.Listenify.SocialSharedPlaylists.isEnabled"
    static let socialCollaborativePlaylists = "com.Listenify.SocialCollaborativePlaylists.isEnabled"
    static let socialMusicDrop = "com.Listenify.SocialMusicDrop.isEnabled"
    static let socialMusicRooms = "com.Listenify.SocialMusicRooms.isEnabled"
    static let socialBlend = "com.Listenify.SocialBlend.isEnabled"
    static let socialGroupDiscovery = "com.Listenify.SocialGroupDiscovery.isEnabled"
    static let socialInvitations = "com.Listenify.SocialInvitations.isEnabled"
    static let socialPresence = "com.Listenify.SocialPresence.isEnabled"
    static let listenAlong = "com.Listenify.ListenAlong.isEnabled"
    static let sharePlay = "com.Listenify.SharePlay.isEnabled"
    static let userProfiles = "com.Listenify.UserProfiles.isEnabled"
    static let socialNotifications = "com.Listenify.SocialNotifications.isEnabled"
    static let moderation = "com.Listenify.Moderation.isEnabled"
    static let firebaseDiagnostics = "com.Listenify.FirebaseDiagnostics.isEnabled"
    static let authService = "com.Listenify.AuthService.isEnabled"
    static let accountSync = "com.Listenify.AccountSync.isEnabled"
    static let deviceSync = "com.Listenify.DeviceSync.isEnabled"
    static let createWatchFace = "com.Listenify.CreateWatchFace.isEnabled"
    static let deviceManagement = "com.Listenify.DeviceManagement.isEnabled"
    static let cloudListeningSync = "com.Listenify.CloudListeningSync.isEnabled"
    static let cloudPlaybackSync = "com.Listenify.CloudPlaybackSync.isEnabled"
    static let cloudPlaylistSync = "com.Listenify.CloudPlaylistSync.isEnabled"
    static let playbackHandoff = "com.Listenify.PlaybackHandoff.isEnabled"
    static let offlineOperationQueue = "com.Listenify.OfflineOperationQueue.isEnabled"
    static let cloudConflictResolution = "com.Listenify.CloudConflictResolution.isEnabled"
    static let openShare = "com.Listenify.OpenShare.isEnabled"
    static let openShareExport = "com.Listenify.OpenShareExport.isEnabled"
    static let openShareSync = "com.Listenify.OpenShareSync.isEnabled"
    static let openShareMerge = "com.Listenify.OpenShareMerge.isEnabled"
    static let macSidebarNavigation = "com.Listenify.MacSidebarNavigation.isEnabled"
    static let macCommands = "com.Listenify.MacCommands.isEnabled"
    static let libraryTools = "com.Listenify.LibraryTools.isEnabled"
    static let intelligentKeyboardSuggestions = "com.Listenify.IntelligentKeyboardSuggestions.isEnabled"
    static let musicCleanMode = "com.Listenify.MusicCleanMode.isEnabled"
    static let musicExtraIntents = "com.Listenify.musicExtraIntents.isEnabled"
    static let stylesConfig = "com.Listenify.StylesConfig.isEnabled"
    static let artistMetadata = "com.Listenify.ArtistMetadata.isEnabled"
    static let spotifyArtistStats = "com.Listenify.SpotifyArtistStats.isEnabled"
    static let adaptiveSearchSessions = "com.Listenify.AdaptiveSearchSessions.isEnabled"
    static let featureFlagInspector = "com.Listenify.FeatureFlagInspector.isEnabled"
    static let songToNote = "com.Listenify.SongToNote.isEnabled"
    static let playerSongNavigation = "com.Listenify.PlayerSongNavigation.isEnabled"
    static let lockScreenLyrics = "com.Listenify.LockScreenLyrics.isEnabled"
    static let playerTransitions = "com.listenify.PlayerTransitions.isEnabled"
    static let paidPlans = "com.Listenify.PaidPlans.isEnabled"

    // AdKit advertising infrastructure. All advertising flags default off.
    static let showAds = "com.Listenify.showAds.isEnabled"
    static let adKit = "com.Listenify.AdKit.isEnabled"
    static let adKitNativeAds = "com.Listenify.AdKit.nativeAds.isEnabled"
    static let adKitBannerAds = "com.Listenify.AdKit.bannerAds.isEnabled"
    static let adKitAudioAds = "com.Listenify.AdKit.audioAds.isEnabled"
    static let adKitVideoAds = "com.Listenify.AdKit.videoAds.isEnabled"
    static let adKitRewardedAds = "com.Listenify.AdKit.rewardedAds.isEnabled"
    static let adKitSponsoredContent = "com.Listenify.AdKit.sponsoredContent.isEnabled"
    static let adKitInterstitialAds = "com.Listenify.AdKit.interstitialAds.isEnabled"
    static let adKitEmergencyKillSwitch = "com.Listenify.AdKit.emergencyKillSwitch.isEnabled"
    static let adKitFrequency = "com.Listenify.AdKit.frequency"
    static let adKitProvider = "com.Listenify.AdKit.provider"

    static let identifierSuffix = "isEnabled"

    static let plistName = "FeatureFlagsList"

    static var all: [String: FeatureFlag] { currentRegistry }

    static func flag(_ identifier: String) -> FeatureFlag? { currentRegistry[identifier] }

    static func isEnabled(_ identifier: String) -> Bool {
        guard let flag = currentRegistry[identifier],
              flag.supportedPlatform.supportsCurrentPlatform else { return false }
        return flag.isEnabled
    }

    static func developmentPhase(_ identifier: String) -> FeatureDevelopmentPhase {
        currentRegistry[identifier]?.developmentPhase ?? .internalPhase
    }

    static func supportedPlatform(_ identifier: String) -> FeatureSupportedPlatform {
        currentRegistry[identifier]?.supportedPlatform ?? .both
    }

    static func isSupportedOnThisPlatform(_ identifier: String) -> Bool {
        currentRegistry[identifier]?.supportedPlatform.supportsCurrentPlatform ?? false
    }

    static func startRemoteUpdates() {
        FeatureFlagsRuntime.shared.startRemoteUpdates()
    }

    static func refreshRemoteFlags() async {
        await FeatureFlagsRuntime.shared.refreshRemoteFlags()
    }

    // MARK: Inspection + local overrides (FFViewController)

    /// Layered snapshot of every known flag, sorted by identifier.
    static var inspections: [FeatureFlagInspection] {
        if Thread.isMainThread {
            _ = FeatureFlagsRuntime.shared.revision
        }
        return FeatureFlagsRuntime.shared.inspections
    }

    /// Currently active local overrides (identifier → enabled).
    static var localOverrides: [String: Bool] {
        if Thread.isMainThread {
            _ = FeatureFlagsRuntime.shared.revision
        }
        return FeatureFlagsRuntime.shared.localOverrides
    }

    /// Local overrides for non-Boolean plist values, keyed by dotted keyPath —
    /// "<identifier>.<field>" for flag fields (e.g. "...isEnabled.SupportedPlatform"),
    /// or the bare key for top-level configuration entries.
    static var localValueOverrides: [String: Any] {
        if Thread.isMainThread {
            _ = FeatureFlagsRuntime.shared.revision
        }
        return FeatureFlagsRuntime.shared.localValueOverrides.mapValues(\.anyValue)
    }

    /// The effective value at a keyPath: local override → server plist → bundled plist.
    static func effectiveValue(forKeyPath keyPath: String) -> Any? {
        if Thread.isMainThread {
            _ = FeatureFlagsRuntime.shared.revision
        }
        return FeatureFlagsRuntime.shared.effectiveValue(forKeyPath: keyPath)
    }

    /// The configured (server ?? bundled) value at a keyPath — what "Restore"
    /// returns to.
    static func configuredValue(forKeyPath keyPath: String) -> Any? {
        if Thread.isMainThread {
            _ = FeatureFlagsRuntime.shared.revision
        }
        return FeatureFlagsRuntime.shared.configuredValue(forKeyPath: keyPath)
    }

    /// Set or clear (`nil`) a local override for any plist value. Overrides
    /// for a flag's IsEnabled/DevelopmentPhase/SupportedPlatform fields feed
    /// the effective registry immediately; other keys are inspector-only.
    static func setLocalValueOverride(_ value: Any?, forKeyPath keyPath: String) {
        FeatureFlagsRuntime.shared.setLocalValueOverride(value, forKeyPath: keyPath)
    }

    /// Date of the last successful remote configuration download, if any.
    static var lastSuccessfulSync: Date? {
        if Thread.isMainThread {
            _ = FeatureFlagsRuntime.shared.revision
        }
        return FeatureFlagsRuntime.shared.lastSuccessfulSync
    }

    /// Set or clear (`nil`) a local override for a flag's enabled state.
    /// Propagates immediately to subsystems observing `.featureFlagsDidChange`.
    static func setLocalOverride(_ value: Bool?, for identifier: String) {
        FeatureFlagsRuntime.shared.setLocalOverride(value, for: identifier)
    }

    /// Fetches, validates and installs the latest remote configuration, then
    /// clears all local overrides. Returns false (and changes nothing) when the
    /// download or the downloaded plist is invalid.
    @discardableResult
    static func resetToServer() async -> Bool {
        await FeatureFlagsRuntime.shared.resetToServer()
    }

    /// Raw bundled plist — the shipped default configuration.
    static var bundledPlistData: Data? {
        FeatureFlagsRuntime.shared.bundledPlistData
    }

    /// Raw plist of the last successfully downloaded server configuration.
    static var serverPlistData: Data? {
        if Thread.isMainThread {
            _ = FeatureFlagsRuntime.shared.revision
        }
        return FeatureFlagsRuntime.shared.serverPlistData
    }

    private static var currentRegistry: [String: FeatureFlag] {
        if Thread.isMainThread {
            _ = FeatureFlagsRuntime.shared.revision
        }
        return FeatureFlagsRuntime.shared.registry
    }
}

extension Notification.Name {
    static let featureFlagsDidChange = Notification.Name("com.Listenify.FeatureFlags.didChange")
}

private struct RemoteFeatureFlagsEnvelope: Decodable, Sendable {
    let plist: String?

    private enum CodingKeys: String, CodingKey {
        case plist
    }
}

private struct FeatureFlagsRuntimeState: Sendable {
    /// Effective registry = base (server ?? bundled) with local overrides applied.
    var registryStorage: [String: FeatureFlag]
    var bundledRegistryStorage: [String: FeatureFlag]
    /// Last validated remote registry; nil until a fetch succeeds.
    var serverRegistryStorage: [String: FeatureFlag]?
    var localOverrides: [String: Bool]
    var localValueOverrides: [String: FFOverrideValue]
    var serverRawPlist: Data?
    var lastSuccessfulSync: Date?
    var refreshTask: Task<Void, Never>?
    var remoteETag: String?
    var remoteLastModified: String?
}

@Observable
private final class FeatureFlagsRuntime: @unchecked Sendable {
    static let shared = FeatureFlagsRuntime()

    @ObservationIgnored private let lock: OSAllocatedUnfairLock<FeatureFlagsRuntimeState>
    @ObservationIgnored private let remoteURL = FeatureFlagsRuntime.configuredRemoteURL()
    @ObservationIgnored private let refreshIntervalNanoseconds: UInt64 = 5_000_000_000
    private static let remoteAnonKey = "sb_publishable_uY6mOVIs1obgOfgCtzOOvg_XIbEz50e"

    private(set) var revision = 0

    private init() {
        let bundledRegistry = Self.loadBundledRegistry()
        let serverRegistry = Self.loadPersistedServerRegistry()
        let overrides = Self.loadLocalOverrides()
        let valueOverrides = Self.loadLocalValueOverrides()
        // Bundled is the floor: a stale persisted server file can never leave a
        // bundled flag without a value.
        let base = bundledRegistry.merging(serverRegistry ?? [:]) { _, server in server }
        lock = OSAllocatedUnfairLock(initialState: FeatureFlagsRuntimeState(
            registryStorage: Self.merged(base: base, overrides: overrides, valueOverrides: valueOverrides),
            bundledRegistryStorage: bundledRegistry,
            serverRegistryStorage: serverRegistry,
            localOverrides: overrides,
            localValueOverrides: valueOverrides,
            serverRawPlist: Self.loadPersistedServerPlist(),
            lastSuccessfulSync: UserDefaults.standard.object(forKey: Self.lastSyncDefaultsKey) as? Date
        ))
    }

    var registry: [String: FeatureFlag] {
        lock.withLock { $0.registryStorage }
    }

    // MARK: Overrides + inspection

    /// Flags whose owning subsystems react to `.featureFlagsDidChange`; every
    /// other flag takes effect on the next launch.
    private static let runtimeReactiveFlags: Set<String> = [
        FeatureFlags.songToNote,
        FeatureFlags.musicExtraIntents,
        FeatureFlags.stylesConfig,
        FeatureFlags.artistMetadata,
        FeatureFlags.spotifyArtistStats,
        FeatureFlags.createWatchFace,
        FeatureFlags.adaptiveSearchSessions,
        FeatureFlags.featureFlagInspector,
        FeatureFlags.playerSongNavigation,
        FeatureFlags.playerTransitions,
        FeatureFlags.paidPlans,
        FeatureFlags.showAds,
        FeatureFlags.adKit,
        FeatureFlags.adKitNativeAds,
        FeatureFlags.adKitBannerAds,
        FeatureFlags.adKitAudioAds,
        FeatureFlags.adKitVideoAds,
        FeatureFlags.adKitRewardedAds,
        FeatureFlags.adKitSponsoredContent,
        FeatureFlags.adKitInterstitialAds,
        FeatureFlags.adKitEmergencyKillSwitch,
    ]

    var inspections: [FeatureFlagInspection] {
        lock.withLock { state in
            let effective = state.registryStorage
            let server = state.serverRegistryStorage
            let bundled = state.bundledRegistryStorage
            let overrides = state.localOverrides
            let identifiers = Set(effective.keys).union(server?.keys ?? [:].keys).union(bundled.keys).union(overrides.keys)
            return identifiers.sorted().map { identifier in
                FeatureFlagInspection(
                    identifier: identifier,
                    effectiveIsEnabled: effective[identifier]?.isEnabled ?? false,
                    serverIsEnabled: server?[identifier]?.isEnabled,
                    bundledIsEnabled: bundled[identifier]?.isEnabled,
                    isLocallyOverridden: overrides[identifier] != nil,
                    developmentPhase: effective[identifier]?.developmentPhase
                        ?? server?[identifier]?.developmentPhase
                        ?? bundled[identifier]?.developmentPhase
                        ?? .internalPhase,
                    supportedPlatform: effective[identifier]?.supportedPlatform
                        ?? server?[identifier]?.supportedPlatform
                        ?? bundled[identifier]?.supportedPlatform
                        ?? .both,
                    appliesAtRuntime: Self.runtimeReactiveFlags.contains(identifier)
                )
            }
        }
    }

    var localOverrides: [String: Bool] {
        lock.withLock { $0.localOverrides }
    }

    var localValueOverrides: [String: FFOverrideValue] {
        lock.withLock { $0.localValueOverrides }
    }

    /// `Any` can't cross the lock's @Sendable boundary — box the result.
    private struct AnyBox: @unchecked Sendable {
        let value: Any?
    }

    /// Layered lookup for one plist keyPath: local value override wins, then
    /// the server plist, then the bundled plist. KeyPaths are "<identifier>.<field>"
    /// for flag dictionary fields and the bare key for top-level entries.
    func effectiveValue(forKeyPath keyPath: String) -> Any? {
        lock.withLock { state in
            if let override = state.localValueOverrides[keyPath] { return AnyBox(value: override.anyValue) }
            return AnyBox(value: Self.value(forKeyPath: keyPath, in: state.serverRawPlist) ?? Self.value(forKeyPath: keyPath, in: Self.currentBundledPlistData()))
        }.value
    }

    func configuredValue(forKeyPath keyPath: String) -> Any? {
        lock.withLock { state in
            AnyBox(value: Self.value(forKeyPath: keyPath, in: state.serverRawPlist) ?? Self.value(forKeyPath: keyPath, in: Self.currentBundledPlistData()))
        }.value
    }

    private static func currentBundledPlistData() -> Data? {
        guard let url = Bundle.main.url(forResource: FeatureFlags.plistName, withExtension: "plist") else { return nil }
        return try? Data(contentsOf: url)
    }

    private static func value(forKeyPath keyPath: String, in data: Data?) -> Any? {
        guard let data,
              let object = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dict = object as? [String: Any] else { return nil }
        if let direct = dict[keyPath] { return direct }
        // Top-level keys contain dots themselves, so resolve by the longest
        // matching prefix, then walk the remaining components downward.
        let allComponents = keyPath.components(separatedBy: ".")
        var components = allComponents
        while components.count > 1 {
            _ = components.removeLast()
            let prefix = components.joined(separator: ".")
            guard let match = dict[prefix] else { continue }
            var current: Any? = match
            for component in allComponents.suffix(allComponents.count - components.count) {
                current = (current as? [String: Any])?[component]
                guard current != nil else { break }
            }
            if let current { return current }
        }
        return nil
    }

    var lastSuccessfulSync: Date? {
        lock.withLock { $0.lastSuccessfulSync }
    }

    var bundledPlistData: Data? {
        guard let url = Bundle.main.url(forResource: FeatureFlags.plistName, withExtension: "plist") else { return nil }
        return try? Data(contentsOf: url)
    }

    var serverPlistData: Data? {
        lock.withLock { $0.serverRawPlist }
    }

    func setLocalOverride(_ value: Bool?, for identifier: String) {
        lock.withLock { state in
            guard state.registryStorage[identifier] != nil else { return }
            state.localOverrides[identifier] = value
            state.registryStorage = Self.merged(base: Self.baseRegistry(state), overrides: state.localOverrides, valueOverrides: state.localValueOverrides)
        }
        persistLocalOverrides()
        notifyChange()
    }

    /// Edits any plist value, not just flag enabled states. Values must be
    /// plist-serializable scalars (Bool, String, numbers, Date, Data);
    /// unrecognized or unserializable values are dropped.
    func setLocalValueOverride(_ value: Any?, forKeyPath keyPath: String) {
        // Convert to the Sendable scalar outside the lock — Any can't cross
        // the @Sendable closure boundary.
        let scalar = value.flatMap(FFOverrideValue.init)
        guard value == nil || scalar != nil else { return }
        lock.withLock { state in
            state.localValueOverrides[keyPath] = scalar
            state.registryStorage = Self.merged(base: Self.baseRegistry(state), overrides: state.localOverrides, valueOverrides: state.localValueOverrides)
        }
        persistLocalValueOverrides()
        notifyChange()
    }

    /// "Reset to Server": download the remote plist unconditionally (no cache,
    /// no conditional headers), validate it, then atomically replace the server
    /// layer and clear local overrides. Nothing changes on failure.
    func resetToServer() async -> Bool {
        guard let (data, httpResponse) = await fetchRemotePlist(useConditionalHeaders: false),
              (200..<300).contains(httpResponse.statusCode),
              !data.isEmpty else {
            return false
        }
        guard let remoteRegistry = Self.decodeRegistry(data: data),
              !remoteRegistry.isEmpty,
              remoteRegistryCoversBundledFlags(remoteRegistry, data: data) else {
            return false
        }
        lock.withLock { state in
            state.serverRegistryStorage = remoteRegistry
            state.serverRawPlist = data
            state.lastSuccessfulSync = Date()
            state.localOverrides.removeAll()
            state.localValueOverrides.removeAll()
            state.registryStorage = Self.merged(base: Self.baseRegistry(state), overrides: state.localOverrides, valueOverrides: state.localValueOverrides)
        }
        storeValidators(from: httpResponse)
        persistServerPlist(data)
        persistLastSync()
        persistLocalOverrides()
        persistLocalValueOverrides()
        notifyChange()
        return true
    }

    func startRemoteUpdates() {
        lock.withLock { state in
            guard state.refreshTask == nil else { return }
            state.refreshTask = Task.detached(priority: .utility) { [self] in
                await refreshRemoteFlags()
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: refreshIntervalNanoseconds)
                    guard !Task.isCancelled else { break }
                    await refreshRemoteFlags()
                }
            }
        }
    }

    func refreshRemoteFlags() async {
        guard let (data, httpResponse) = await fetchRemotePlist(useConditionalHeaders: true) else {
            return
        }
        if httpResponse.statusCode == 304 {
            return
        }
        guard (200..<300).contains(httpResponse.statusCode), !data.isEmpty else {
            return
        }

        guard let remoteRegistry = Self.decodeRegistry(data: data),
              !remoteRegistry.isEmpty,
              remoteRegistryCoversBundledFlags(remoteRegistry, data: data) else {
            storeValidators(from: httpResponse)
            return
        }

        let changed = lock.withLock { state -> Bool in
            let serverChanged = remoteRegistry != state.serverRegistryStorage || state.serverRawPlist != data
            state.serverRegistryStorage = remoteRegistry
            state.serverRawPlist = data
            state.lastSuccessfulSync = Date()
            let merged = Self.merged(base: Self.baseRegistry(state), overrides: state.localOverrides, valueOverrides: state.localValueOverrides)
            defer { state.registryStorage = merged }
            return serverChanged || merged != state.registryStorage
        }
        storeValidators(from: httpResponse)
        persistServerPlist(data)
        persistLastSync()

        if changed {
            notifyChange()
        }
    }

    private func validators() -> (String?, String?) {
        lock.withLock { ($0.remoteETag, $0.remoteLastModified) }
    }

    /// Fetches the plist document from the PaidKit API, which reads
    /// pk_private.pk_configuration key `global_feature_flags`.
    private func fetchRemotePlist(useConditionalHeaders: Bool) async -> (Data, HTTPURLResponse)? {
        var components = URLComponents(url: remoteURL, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "refreshedAt", value: String(Int(Date().timeIntervalSince1970)))]
        var request = URLRequest(url: components?.url ?? remoteURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue(Self.remoteAnonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(Self.remoteAnonKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if useConditionalHeaders {
            let (etag, lastModified) = validators()
            if let etag {
                request.setValue(etag, forHTTPHeaderField: "If-None-Match")
            }
            if let lastModified {
                request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since")
            }
        }
        guard let (body, response) = try? await URLSession.shared.data(for: request),
              let httpResponse = response as? HTTPURLResponse else {
            return nil
        }
        if httpResponse.statusCode == 304 {
            return (Data(), httpResponse)
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            return (Data(), httpResponse)
        }
        guard let envelope = try? JSONDecoder().decode(RemoteFeatureFlagsEnvelope.self, from: body),
              let plist = envelope.plist,
              let data = plist.data(using: .utf8), !data.isEmpty else {
            return nil
        }
        return (data, httpResponse)
    }

    // MARK: Effective registry

    /// The layer server values come from: remote registry once a fetch has
    /// succeeded (merged over the bundled floor), bundled otherwise.
    private static func baseRegistry(_ state: FeatureFlagsRuntimeState) -> [String: FeatureFlag] {
        guard let server = state.serverRegistryStorage else { return state.bundledRegistryStorage }
        return state.bundledRegistryStorage.merging(server) { _, server in server }
    }

    private static func merged(base: [String: FeatureFlag], overrides: [String: Bool], valueOverrides: [String: FFOverrideValue] = [:]) -> [String: FeatureFlag] {
        var result = base
        for (identifier, enabled) in overrides {
            guard let flag = result[identifier] else { continue }
            result[identifier] = FeatureFlag(
                identifier: flag.identifier,
                isEnabled: enabled,
                developmentPhase: flag.developmentPhase,
                supportedPlatform: flag.supportedPlatform
            )
        }
        // Field-level overrides ("<identifier>.IsEnabled" etc.) feed the
        // effective registry so the inspector can edit real behavior, not
        // just display text. Only recognized field shapes are applied.
        for (keyPath, value) in valueOverrides {
            guard let dot = keyPath.lastIndex(of: ".") else { continue }
            let identifier = String(keyPath[..<dot])
            let field = String(keyPath[keyPath.index(after: dot)...])
            guard identifier.hasSuffix(FeatureFlags.identifierSuffix),
                  let flag = result[identifier] else { continue }
            switch (field, value) {
            case ("IsEnabled", .bool(let enabled)):
                result[identifier] = FeatureFlag(identifier: identifier, isEnabled: enabled, developmentPhase: flag.developmentPhase, supportedPlatform: flag.supportedPlatform)
            case ("DevelopmentPhase", .string(let raw)):
                if let phase = FeatureDevelopmentPhase(rawValue: raw) {
                    result[identifier] = FeatureFlag(identifier: identifier, isEnabled: flag.isEnabled, developmentPhase: phase, supportedPlatform: flag.supportedPlatform)
                }
            case ("SupportedPlatform", .string(let raw)):
                if let platform = FeatureSupportedPlatform(rawValue: raw) {
                    result[identifier] = FeatureFlag(identifier: identifier, isEnabled: flag.isEnabled, developmentPhase: flag.developmentPhase, supportedPlatform: platform)
                }
            default:
                break
            }
        }
        return result
    }

    private func notifyChange() {
        Task { @MainActor in
            revision += 1
            NotificationCenter.default.post(name: .featureFlagsDidChange, object: nil)
        }
    }

    // MARK: Override + server-config persistence

    private static let lastSyncDefaultsKey = "com.Listenify.FeatureFlags.lastSuccessfulSync"

    private static func storageDirectory() -> URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let directory = support.appendingPathComponent("OpenTune", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static var overridesURL: URL? {
        storageDirectory()?.appendingPathComponent("FeatureFlagsOverrides.plist")
    }

    private static var valueOverridesURL: URL? {
        storageDirectory()?.appendingPathComponent("FeatureFlagsValueOverrides.plist")
    }

    private static var serverPlistURL: URL? {
        storageDirectory()?.appendingPathComponent("FeatureFlagsServer.plist")
    }

    private func persistLocalOverrides() {
        let overrides = lock.withLock { $0.localOverrides }
        guard let url = Self.overridesURL else { return }
        if overrides.isEmpty {
            try? FileManager.default.removeItem(at: url)
        } else if let data = try? PropertyListSerialization.data(fromPropertyList: overrides, format: .xml, options: 0) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func loadLocalOverrides() -> [String: Bool] {
        guard let url = overridesURL,
              let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let raw = plist as? [String: Any] else {
            return [:]
        }
        var overrides: [String: Bool] = [:]
        for (identifier, value) in raw {
            guard identifier.hasSuffix(FeatureFlags.identifierSuffix),
                  let number = value as? NSNumber else { continue }
            overrides[identifier] = number.boolValue
        }
        return overrides
    }

    private func persistLocalValueOverrides() {
        let overrides = lock.withLock { $0.localValueOverrides }.mapValues(\.anyValue)
        guard let url = Self.valueOverridesURL else { return }
        if overrides.isEmpty {
            try? FileManager.default.removeItem(at: url)
        } else if let data = try? PropertyListSerialization.data(fromPropertyList: overrides, format: .xml, options: 0) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func loadLocalValueOverrides() -> [String: FFOverrideValue] {
        guard let url = valueOverridesURL,
              let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let raw = plist as? [String: Any] else {
            return [:]
        }
        return raw.compactMapValues(FFOverrideValue.init)
    }

    private func persistServerPlist(_ data: Data) {
        guard let url = Self.serverPlistURL else { return }
        try? data.write(to: url, options: .atomic)
    }

    private static func loadPersistedServerPlist() -> Data? {
        guard let url = serverPlistURL else { return nil }
        return try? Data(contentsOf: url)
    }

    private static func loadPersistedServerRegistry() -> [String: FeatureFlag]? {
        guard let data = loadPersistedServerPlist(),
              let registry = decodeRegistry(data: data),
              !registry.isEmpty else {
            return nil
        }
        return registry
    }

    private func persistLastSync() {
        let date = lock.withLock { $0.lastSuccessfulSync }
        UserDefaults.standard.set(date, forKey: Self.lastSyncDefaultsKey)
    }

    private func storeValidators(from response: HTTPURLResponse) {
        lock.withLock { state in
            state.remoteETag = response.value(forHTTPHeaderField: "ETag") ?? state.remoteETag
            state.remoteLastModified = response.value(forHTTPHeaderField: "Last-Modified") ?? state.remoteLastModified
        }
    }

    private static func configuredRemoteURL() -> URL {
        #if DEBUG
        if let override = UserDefaults.standard.string(forKey: "FeatureFlagsRemoteURL"),
           let url = URL(string: override) {
            return url
        }
        #endif
        // PaidKit API public route reads pk_private.pk_configuration key
        // `global_feature_flags`. GitHub raw hosting is no longer used.
        return URL(string: "https://hgsnppteyotryzcslzvt.supabase.co/functions/v1/pk-api/v1/feature-flags")!
    }

    private static let allowedAdKitFrequencyValues: Set<String> = [
        "disabled", "minimal", "low", "balanced", "high", "maximum", "custom",
    ]

    private static let allowedAdKitProviderValues: Set<String> = [
        "automatic", "googleAdMob", "listenifyAds", "custom", "mock", "none",
    ]

    private static func propertyListDictionary(data: Data) -> [String: Any]? {
        guard let propertyList = try? PropertyListSerialization.propertyList(from: data, format: nil) else {
            return nil
        }
        return propertyList as? [String: Any]
    }

    /// Validates a remote plist before it can replace the active registry:
    /// every bundled flag must exist, every bundled top-level configuration key
    /// must exist with the same type, and AdKit's string configuration values
    /// must be valid enum raw values. This keeps malformed or partial remote
    /// files, including bad frequency/provider values, from taking effect.
    private func remoteRegistryCoversBundledFlags(_ remoteRegistry: [String: FeatureFlag], data: Data) -> Bool {
        guard let remotePlist = Self.propertyListDictionary(data: data) else { return false }
        let bundledRegistry = lock.withLock { $0.bundledRegistryStorage }
        guard bundledRegistry.keys.allSatisfy({ remoteRegistry[$0] != nil }) else { return false }

        let bundledPlist = Self.currentBundledPlistData().flatMap { Self.propertyListDictionary(data: $0) } ?? [:]
        for (key, bundledValue) in bundledPlist where !key.hasSuffix(FeatureFlags.identifierSuffix) {
            guard let remoteValue = remotePlist[key] else { return false }
            if bundledValue is String, !(remoteValue is String) { return false }
            if bundledValue is NSNumber, !(remoteValue is NSNumber) { return false }
        }
        if bundledPlist[FeatureFlags.adKitFrequency] != nil {
            guard let frequency = remotePlist[FeatureFlags.adKitFrequency] as? String,
                  Self.allowedAdKitFrequencyValues.contains(frequency) else { return false }
        }
        if bundledPlist[FeatureFlags.adKitProvider] != nil {
            guard let provider = remotePlist[FeatureFlags.adKitProvider] as? String,
                  Self.allowedAdKitProviderValues.contains(provider) else { return false }
        }
        return true
    }

    private static func loadBundledRegistry() -> [String: FeatureFlag] {
        guard let url = Bundle.main.url(forResource: FeatureFlags.plistName, withExtension: "plist"),
              let data = try? Data(contentsOf: url) else {
            return [:]
        }
        return decodeRegistry(data: data) ?? [:]
    }

    private static func decodeRegistry(data: Data) -> [String: FeatureFlag]? {
        guard let propertyList = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let entries = propertyList as? [String: Any] else {
            return nil
        }

        var flags: [String: FeatureFlag] = [:]
        for (identifier, value) in entries {
            guard identifier.hasSuffix(FeatureFlags.identifierSuffix) else { continue }
            let enabled: Bool
            let phase: FeatureDevelopmentPhase
            let platform: FeatureSupportedPlatform
            if let dictionary = value as? [String: Any] {
                guard let enabledNumber = dictionary["IsEnabled"] as? NSNumber,
                      let phaseRawValue = dictionary["DevelopmentPhase"] as? String,
                      let parsedPhase = FeatureDevelopmentPhase(rawValue: phaseRawValue),
                      let platformRawValue = dictionary["SupportedPlatform"] as? String,
                      let parsedPlatform = FeatureSupportedPlatform(rawValue: platformRawValue) else {
                    return nil
                }
                enabled = enabledNumber.boolValue
                phase = parsedPhase
                platform = parsedPlatform
            } else if let number = value as? NSNumber {
                enabled = number.boolValue
                phase = .production
                platform = .both
            } else {
                return nil
            }
            flags[identifier] = FeatureFlag(
                identifier: identifier,
                isEnabled: enabled,
                developmentPhase: phase,
                supportedPlatform: platform
            )
        }
        return flags
    }
}
