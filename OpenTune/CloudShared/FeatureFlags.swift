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
    static let settings = "com.Listenify.Settings.isEnabled"
    static let deepLinks = "com.Listenify.DeepLinks.isEnabled"
    static let appIntents = "com.Listenify.AppIntents.isEnabled"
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
    static let adaptiveSearchSessions = "com.Listenify.AdaptiveSearchSessions.isEnabled"
    static let featureFlagInspector = "com.Listenify.FeatureFlagInspector.isEnabled"
    static let playerSongNavigation = "com.Listenify.PlayerSongNavigation.isEnabled"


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

private struct FeatureFlagsRuntimeState: Sendable {
    /// Effective registry = base (server ?? bundled) with local overrides applied.
    var registryStorage: [String: FeatureFlag]
    var bundledRegistryStorage: [String: FeatureFlag]
    /// Last validated remote registry; nil until a fetch succeeds.
    var serverRegistryStorage: [String: FeatureFlag]?
    var localOverrides: [String: Bool]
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

    private(set) var revision = 0

    private init() {
        let bundledRegistry = Self.loadBundledRegistry()
        let serverRegistry = Self.loadPersistedServerRegistry()
        let overrides = Self.loadLocalOverrides()
        // Bundled is the floor: a stale persisted server file can never leave a
        // bundled flag without a value.
        let base = bundledRegistry.merging(serverRegistry ?? [:]) { _, server in server }
        lock = OSAllocatedUnfairLock(initialState: FeatureFlagsRuntimeState(
            registryStorage: Self.merged(base: base, overrides: overrides),
            bundledRegistryStorage: bundledRegistry,
            serverRegistryStorage: serverRegistry,
            localOverrides: overrides,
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
        FeatureFlags.musicExtraIntents,
        FeatureFlags.stylesConfig,
        FeatureFlags.artistMetadata,
        FeatureFlags.adaptiveSearchSessions,
        FeatureFlags.featureFlagInspector,
        FeatureFlags.playerSongNavigation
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
            state.registryStorage = Self.merged(base: Self.baseRegistry(state), overrides: state.localOverrides)
        }
        persistLocalOverrides()
        notifyChange()
    }

    /// "Reset to Server": download the remote plist unconditionally (no cache,
    /// no conditional headers), validate it, then atomically replace the server
    /// layer and clear local overrides. Nothing changes on failure.
    func resetToServer() async -> Bool {
        var request = URLRequest(url: remoteURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode),
              !data.isEmpty else {
            return false
        }
        guard let remoteRegistry = Self.decodeRegistry(data: data),
              !remoteRegistry.isEmpty,
              remoteRegistryCoversBundledFlags(remoteRegistry) else {
            return false
        }
        lock.withLock { state in
            state.serverRegistryStorage = remoteRegistry
            state.serverRawPlist = data
            state.lastSuccessfulSync = Date()
            state.localOverrides.removeAll()
            state.registryStorage = Self.merged(base: Self.baseRegistry(state), overrides: state.localOverrides)
        }
        storeValidators(from: httpResponse)
        persistServerPlist(data)
        persistLastSync()
        persistLocalOverrides()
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
        var components = URLComponents(url: remoteURL, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "refreshedAt", value: String(Int(Date().timeIntervalSince1970)))]
        var request = URLRequest(url: components?.url ?? remoteURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        let (etag, lastModified) = validators()
        if let etag {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        if let lastModified {
            request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since")
        }

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let httpResponse = response as? HTTPURLResponse else {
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
              remoteRegistryCoversBundledFlags(remoteRegistry) else {
            storeValidators(from: httpResponse)
            return
        }

        let changed = lock.withLock { state -> Bool in
            let serverChanged = remoteRegistry != state.serverRegistryStorage
            state.serverRegistryStorage = remoteRegistry
            state.serverRawPlist = data
            state.lastSuccessfulSync = Date()
            let merged = Self.merged(base: Self.baseRegistry(state), overrides: state.localOverrides)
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

    // MARK: Effective registry

    /// The layer server values come from: remote registry once a fetch has
    /// succeeded (merged over the bundled floor), bundled otherwise.
    private static func baseRegistry(_ state: FeatureFlagsRuntimeState) -> [String: FeatureFlag] {
        guard let server = state.serverRegistryStorage else { return state.bundledRegistryStorage }
        return state.bundledRegistryStorage.merging(server) { _, server in server }
    }

    private static func merged(base: [String: FeatureFlag], overrides: [String: Bool]) -> [String: FeatureFlag] {
        guard !overrides.isEmpty else { return base }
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
        return URL(string: "https://raw.githubusercontent.com/dylans2010/Opentune/main/OpenTune/CloudShared/FeatureFlagsList.plist")!
    }

    private func remoteRegistryCoversBundledFlags(_ remoteRegistry: [String: FeatureFlag]) -> Bool {
        lock.withLock { state in
            state.bundledRegistryStorage.keys.allSatisfy { remoteRegistry[$0] != nil }
        }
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
