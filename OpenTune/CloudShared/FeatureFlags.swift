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
    static let app = "com.OpenTunes.App.isEnabled"
    static let onboarding = "com.OpenTunes.Onboarding.isEnabled"
    static let home = "com.OpenTunes.Home.isEnabled"
    static let search = "com.OpenTunes.Search.isEnabled"
    static let library = "com.OpenTunes.Library.isEnabled"
    static let player = "com.OpenTunes.Player.isEnabled"
    static let queue = "com.OpenTunes.Queue.isEnabled"
    static let lyrics = "com.OpenTunes.Lyrics.isEnabled"
    static let settings = "com.OpenTunes.Settings.isEnabled"
    static let deepLinks = "com.OpenTunes.DeepLinks.isEnabled"
    static let appIntents = "com.OpenTunes.AppIntents.isEnabled"
    static let spotlightIndex = "com.OpenTunes.SpotlightIndex.isEnabled"
    static let widgets = "com.OpenTunes.Widgets.isEnabled"
    static let shareExtension = "com.OpenTunes.ShareExtension.isEnabled"
    static let feedback = "com.OpenTunes.Feedback.isEnabled"
    static let updateChecker = "com.OpenTunes.UpdateChecker.isEnabled"
    static let playbackEngine = "com.OpenTunes.PlaybackEngine.isEnabled"
    static let playbackSpeed = "com.OpenTunes.PlaybackSpeed.isEnabled"
    static let sleepTimer = "com.OpenTunes.SleepTimer.isEnabled"
    static let sectionRepeat = "com.OpenTunes.SectionRepeat.isEnabled"
    static let downloads = "com.OpenTunes.Downloads.isEnabled"
    static let playlists = "com.OpenTunes.Playlists.isEnabled"
    static let likedSongs = "com.OpenTunes.LikedSongs.isEnabled"
    static let audioEffects = "com.OpenTunes.AudioEffects.isEnabled"
    static let transitions = "com.OpenTunes.Transitions.isEnabled"
    static let musicHaptics = "com.OpenTunes.MusicHaptics.isEnabled"
    static let sing = "com.OpenTunes.Sing.isEnabled"
    static let vocalSeparation = "com.OpenTunes.VocalSeparation.isEnabled"
    static let carNowPlaying = "com.OpenTunes.CarNowPlaying.isEnabled"
    static let radio = "com.OpenTunes.Radio.isEnabled"
    static let intelligentDownloads = "com.OpenTunes.IntelligentDownloads.isEnabled"
    static let offlineMix = "com.OpenTunes.OfflineMix.isEnabled"
    static let motionArtwork = "com.OpenTunes.MotionArtwork.isEnabled"
    static let recommendations = "com.OpenTunes.Recommendations.isEnabled"
    static let predictiveHome = "com.OpenTunes.PredictiveHome.isEnabled"
    static let musicMemory = "com.OpenTunes.MusicMemory.isEnabled"
    static let intelligentShuffle = "com.OpenTunes.IntelligentShuffle.isEnabled"
    static let dj = "com.OpenTunes.DJ.isEnabled"
    static let djVoice = "com.OpenTunes.DJVoice.isEnabled"
    static let moodStations = "com.OpenTunes.MoodStations.isEnabled"
    static let rediscover = "com.OpenTunes.Rediscover.isEnabled"
    static let generatePlaylist = "com.OpenTunes.GeneratePlaylist.isEnabled"
    static let playlistSuggestions = "com.OpenTunes.PlaylistSuggestions.isEnabled"
    static let listeningStatistics = "com.OpenTunes.ListeningStatistics.isEnabled"
    static let backupRestore = "com.OpenTunes.BackupRestore.isEnabled"
    static let storageManagement = "com.OpenTunes.StorageManagement.isEnabled"
    static let concerts = "com.OpenTunes.Concerts.isEnabled"
    static let socialFeatures = "com.OpenTunes.SocialFeatures.isEnabled"
    static let audioExperienceService = "com.OpenTune.AudioExperienceService.isEnabled"
    static let socialMessages = "com.OpenTunes.SocialMessages.isEnabled"
    static let socialFriends = "com.OpenTunes.SocialFriends.isEnabled"
    static let socialSharedPlaylists = "com.OpenTunes.SocialSharedPlaylists.isEnabled"
    static let socialCollaborativePlaylists = "com.OpenTunes.SocialCollaborativePlaylists.isEnabled"
    static let socialMusicDrop = "com.OpenTunes.SocialMusicDrop.isEnabled"
    static let socialMusicRooms = "com.OpenTunes.SocialMusicRooms.isEnabled"
    static let socialBlend = "com.OpenTunes.SocialBlend.isEnabled"
    static let socialGroupDiscovery = "com.OpenTunes.SocialGroupDiscovery.isEnabled"
    static let socialInvitations = "com.OpenTunes.SocialInvitations.isEnabled"
    static let socialPresence = "com.OpenTunes.SocialPresence.isEnabled"
    static let listenAlong = "com.OpenTunes.ListenAlong.isEnabled"
    static let sharePlay = "com.OpenTunes.SharePlay.isEnabled"
    static let userProfiles = "com.OpenTunes.UserProfiles.isEnabled"
    static let socialNotifications = "com.OpenTunes.SocialNotifications.isEnabled"
    static let moderation = "com.OpenTunes.Moderation.isEnabled"
    static let firebaseDiagnostics = "com.OpenTunes.FirebaseDiagnostics.isEnabled"
    static let authService = "com.OpenTunes.AuthService.isEnabled"
    static let accountSync = "com.OpenTunes.AccountSync.isEnabled"
    static let deviceSync = "com.OpenTunes.DeviceSync.isEnabled"
    static let deviceManagement = "com.OpenTunes.DeviceManagement.isEnabled"
    static let cloudListeningSync = "com.OpenTunes.CloudListeningSync.isEnabled"
    static let cloudPlaybackSync = "com.OpenTunes.CloudPlaybackSync.isEnabled"
    static let cloudPlaylistSync = "com.OpenTunes.CloudPlaylistSync.isEnabled"
    static let playbackHandoff = "com.OpenTunes.PlaybackHandoff.isEnabled"
    static let offlineOperationQueue = "com.OpenTunes.OfflineOperationQueue.isEnabled"
    static let cloudConflictResolution = "com.OpenTunes.CloudConflictResolution.isEnabled"
    static let openShare = "com.OpenTunes.OpenShare.isEnabled"
    static let openShareExport = "com.OpenTunes.OpenShareExport.isEnabled"
    static let openShareSync = "com.OpenTunes.OpenShareSync.isEnabled"
    static let openShareMerge = "com.OpenTunes.OpenShareMerge.isEnabled"
    static let macSidebarNavigation = "com.OpenTunes.MacSidebarNavigation.isEnabled"
    static let macCommands = "com.OpenTunes.MacCommands.isEnabled"
    static let libraryTools = "com.OpenTunes.LibraryTools.isEnabled"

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
