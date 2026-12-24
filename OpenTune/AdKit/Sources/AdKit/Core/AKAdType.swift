import Foundation

/// Advertising formats supported by AdKit.
///
/// Every format has its own eligibility, placement, frequency and provider
/// capability rules. Unsupported formats fail closed and never interrupt
/// Listenify playback.
public enum AKAdType: String, Codable, CaseIterable, Sendable, Hashable {
    case native
    case banner
    case audio
    case video
    case rewarded
    case sponsoredPlaylist
    case sponsoredRecommendation
    case interstitial
    case firstPartyPromotional
    case customCampaign

    public var displayName: String {
        switch self {
        case .native: return "Native"
        case .banner: return "Banner"
        case .audio: return "Audio"
        case .video: return "Video"
        case .rewarded: return "Rewarded"
        case .sponsoredPlaylist: return "Sponsored Playlist"
        case .sponsoredRecommendation: return "Sponsored Recommendation"
        case .interstitial: return "Interstitial"
        case .firstPartyPromotional: return "First-Party Promotional"
        case .customCampaign: return "Custom Campaign"
        }
    }

    /// Full-screen formats that need an explicit presentation surface.
    public var isFullScreen: Bool {
        switch self {
        case .rewarded, .interstitial, .video:
            return true
        default:
            return false
        }
    }

    /// Rewarded ads are always an explicit opt-in.
    public var requiresUserOptIn: Bool {
        self == .rewarded
    }

    /// Audio ads may only be inserted at an eligible track boundary.
    public var isTrackBoundaryOnly: Bool {
        self == .audio
    }

    /// Formats that consume a listener's music slot and therefore need
    /// independently licensed content (never Apple Music).
    public var requiresIndependentlyLicensedContent: Bool {
        switch self {
        case .audio, .video, .interstitial:
            return true
        default:
            return false
        }
    }

    /// Sponsored formats always carry a clear sponsored disclosure.
    public var isSponsored: Bool {
        switch self {
        case .sponsoredPlaylist, .sponsoredRecommendation, .firstPartyPromotional, .customCampaign:
            return true
        default:
            return false
        }
    }

    public var defaultDisclosure: AKAdDisclosureKind {
        switch self {
        case .sponsoredPlaylist, .sponsoredRecommendation:
            return .sponsored
        case .firstPartyPromotional:
            return .promoted
        default:
            return .advertisement
        }
    }
}

/// The disclosure label a creative must show.
public enum AKAdDisclosureKind: String, Codable, CaseIterable, Sendable, Hashable {
    case advertisement
    case sponsored
    case promoted
    case firstParty

    public var label: String {
        switch self {
        case .advertisement: return "Ad"
        case .sponsored: return "Sponsored"
        case .promoted: return "Promoted"
        case .firstParty: return "From Listenify"
        }
    }

    public var accessibilityLabel: String {
        switch self {
        case .advertisement: return "Advertisement"
        case .sponsored: return "Sponsored content"
        case .promoted: return "Promoted content"
        case .firstParty: return "First-party promotion from Listenify"
        }
    }
}

/// Eligible Listenify surfaces and explicitly prohibited surfaces.
///
/// Prohibited surfaces (lyrics, critical playback controls, authentication,
/// permission dialogs, error recovery and CarPlay) can never serve ads, even
/// with debug overrides or Maximum frequency.
public enum AKAdPlacement: String, Codable, CaseIterable, Sendable, Hashable {
    case home
    case search
    case discovery
    case recommendations
    case playlistBrowsing
    case artistBrowsing
    case albumBrowsing
    case sponsoredContent
    case playbackTransition
    case appTransition

    // Prohibited surfaces. They remain in the model so every caller is
    // checked by the same fail-closed policy instead of silently bypassing it.
    case lyrics
    case playerControls
    case authentication
    case permissionDialog
    case errorRecovery
    case carPlay

    public var displayName: String {
        switch self {
        case .home: return "Home"
        case .search: return "Search"
        case .discovery: return "Discovery"
        case .recommendations: return "Recommendations"
        case .playlistBrowsing: return "Playlist Browsing"
        case .artistBrowsing: return "Artist Browsing"
        case .albumBrowsing: return "Album Browsing"
        case .sponsoredContent: return "Sponsored Content"
        case .playbackTransition: return "Playback Transition"
        case .appTransition: return "App Transition"
        case .lyrics: return "Lyrics"
        case .playerControls: return "Player Controls"
        case .authentication: return "Authentication"
        case .permissionDialog: return "Permission Dialog"
        case .errorRecovery: return "Error Recovery"
        case .carPlay: return "CarPlay"
        }
    }

    public var isProhibitedSurface: Bool {
        switch self {
        case .lyrics, .playerControls, .authentication, .permissionDialog, .errorRecovery, .carPlay:
            return true
        default:
            return false
        }
    }

    /// Formats this placement can serve. Prohibited placements serve none.
    public var allowedAdTypes: Set<AKAdType> {
        switch self {
        case .home:
            return [.native, .banner, .sponsoredPlaylist, .sponsoredRecommendation, .firstPartyPromotional, .customCampaign]
        case .search:
            return [.native, .banner, .firstPartyPromotional, .customCampaign]
        case .discovery:
            return [.native, .banner, .sponsoredPlaylist, .sponsoredRecommendation]
        case .recommendations:
            return [.native, .sponsoredPlaylist, .sponsoredRecommendation, .firstPartyPromotional]
        case .playlistBrowsing:
            return [.banner, .native, .sponsoredPlaylist]
        case .artistBrowsing:
            return [.native, .banner, .sponsoredRecommendation]
        case .albumBrowsing:
            return [.native, .banner, .firstPartyPromotional]
        case .sponsoredContent:
            return [.sponsoredPlaylist, .sponsoredRecommendation, .native, .banner, .customCampaign, .firstPartyPromotional]
        case .playbackTransition:
            return [.audio]
        case .appTransition:
            return [.rewarded, .interstitial]
        case .lyrics, .playerControls, .authentication, .permissionDialog, .errorRecovery, .carPlay:
            return []
        }
    }

    public func allows(_ adType: AKAdType) -> Bool {
        !isProhibitedSurface && allowedAdTypes.contains(adType)
    }
}
