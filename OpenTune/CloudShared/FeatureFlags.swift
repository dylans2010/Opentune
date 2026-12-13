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
    var registryStorage: [String: FeatureFlag]
    var bundledRegistryStorage: [String: FeatureFlag]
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
        lock = OSAllocatedUnfairLock(initialState: FeatureFlagsRuntimeState(
            registryStorage: bundledRegistry,
            bundledRegistryStorage: bundledRegistry
        ))
    }

    var registry: [String: FeatureFlag] {
        lock.withLock { $0.registryStorage }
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
        guard remoteRegistry != registry else {
            storeValidators(from: httpResponse)
            return
        }

        lock.withLock { state in
            state.registryStorage = remoteRegistry
        }
        storeValidators(from: httpResponse)

        await MainActor.run {
            revision += 1
            NotificationCenter.default.post(name: .featureFlagsDidChange, object: nil)
        }
    }

    private func validators() -> (String?, String?) {
        lock.withLock { ($0.remoteETag, $0.remoteLastModified) }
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
