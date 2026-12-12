import Foundation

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

struct FeatureFlag: Sendable {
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


    static let identifierSuffix = "isEnabled"

    static let plistName = "FeatureFlagsList"

    static var all: [String: FeatureFlag] { registry }

    static func flag(_ identifier: String) -> FeatureFlag? { registry[identifier] }

    static func isEnabled(_ identifier: String) -> Bool {
        guard let flag = registry[identifier],
              flag.supportedPlatform.supportsCurrentPlatform else { return false }
        return flag.isEnabled
    }

    static func developmentPhase(_ identifier: String) -> FeatureDevelopmentPhase {
        registry[identifier]?.developmentPhase ?? .internalPhase
    }

    static func supportedPlatform(_ identifier: String) -> FeatureSupportedPlatform {
        registry[identifier]?.supportedPlatform ?? .both
    }

    static func isSupportedOnThisPlatform(_ identifier: String) -> Bool {
        registry[identifier]?.supportedPlatform.supportsCurrentPlatform ?? false
    }

    private static let registry: [String: FeatureFlag] = loadRegistry()

    private static func loadRegistry() -> [String: FeatureFlag] {
        guard let url = Bundle.main.url(forResource: plistName, withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let propertyList = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let entries = propertyList as? [String: Any] else {
            return [:]
        }

        var flags: [String: FeatureFlag] = [:]
        for (identifier, value) in entries {
            guard identifier.hasSuffix(identifierSuffix) else { continue }
            let enabled: Bool
            let phase: FeatureDevelopmentPhase
            let platform: FeatureSupportedPlatform
            if let dictionary = value as? [String: Any] {
                enabled = (dictionary["IsEnabled"] as? NSNumber)?.boolValue ?? false
                phase = (dictionary["DevelopmentPhase"] as? String)
                    .flatMap(FeatureDevelopmentPhase.init(rawValue:)) ?? .internalPhase
                platform = (dictionary["SupportedPlatform"] as? String)
                    .flatMap(FeatureSupportedPlatform.init(rawValue:)) ?? .both
            } else if let number = value as? NSNumber {
                enabled = number.boolValue
                phase = .production
                platform = .both
            } else {
                enabled = false
                phase = .internalPhase
                platform = .both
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
