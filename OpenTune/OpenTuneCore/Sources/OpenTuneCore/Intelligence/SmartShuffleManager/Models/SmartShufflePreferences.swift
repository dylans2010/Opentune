import Foundation

public struct SmartShufflePreferences: Codable, Hashable, Sendable {
    public var discovery: Double
    public var rediscovery: Double
    public var artistDiversity: Int
    public var genreDiversity: Int
    public var repetitionWindow: Double
    public var transitionCompatibility: Double
    public var sessionAdaptation: Double
    public var playlistOnly: Bool
    public var allowExternalDiscovery: Bool
    public var avoidRecentlyPlayed: Bool
    public var allowExplicit: Bool
    public var offlineOnly: Bool

    public static let `default` = SmartShufflePreferences()

    public init(
        discovery: Double = 0.45,
        rediscovery: Double = 0.35,
        artistDiversity: Int = 2,
        genreDiversity: Int = 2,
        repetitionWindow: Double = 6,
        transitionCompatibility: Double = 0.6,
        sessionAdaptation: Double = 0.7,
        playlistOnly: Bool = false,
        allowExternalDiscovery: Bool = false,
        avoidRecentlyPlayed: Bool = true,
        allowExplicit: Bool = true,
        offlineOnly: Bool = false
    ) {
        self.discovery = discovery.clamped01
        self.rediscovery = rediscovery.clamped01
        self.artistDiversity = min(max(artistDiversity, 1), 4)
        self.genreDiversity = min(max(genreDiversity, 1), 4)
        self.repetitionWindow = min(max(repetitionWindow, 0), 72)
        self.transitionCompatibility = transitionCompatibility.clamped01
        self.sessionAdaptation = sessionAdaptation.clamped01
        self.playlistOnly = playlistOnly
        self.allowExternalDiscovery = allowExternalDiscovery
        self.avoidRecentlyPlayed = avoidRecentlyPlayed
        self.allowExplicit = allowExplicit
        self.offlineOnly = offlineOnly
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            discovery: try c.decodeIfPresent(Double.self, forKey: .discovery) ?? 0.45,
            rediscovery: try c.decodeIfPresent(Double.self, forKey: .rediscovery) ?? 0.35,
            artistDiversity: try c.decodeIfPresent(Int.self, forKey: .artistDiversity) ?? 2,
            genreDiversity: try c.decodeIfPresent(Int.self, forKey: .genreDiversity) ?? 2,
            repetitionWindow: try c.decodeIfPresent(Double.self, forKey: .repetitionWindow) ?? 6,
            transitionCompatibility: try c.decodeIfPresent(Double.self, forKey: .transitionCompatibility) ?? 0.6,
            sessionAdaptation: try c.decodeIfPresent(Double.self, forKey: .sessionAdaptation) ?? 0.7,
            playlistOnly: try c.decodeIfPresent(Bool.self, forKey: .playlistOnly) ?? false,
            allowExternalDiscovery: try c.decodeIfPresent(Bool.self, forKey: .allowExternalDiscovery) ?? false,
            avoidRecentlyPlayed: try c.decodeIfPresent(Bool.self, forKey: .avoidRecentlyPlayed) ?? true,
            allowExplicit: try c.decodeIfPresent(Bool.self, forKey: .allowExplicit) ?? true,
            offlineOnly: try c.decodeIfPresent(Bool.self, forKey: .offlineOnly) ?? false
        )
    }

    public var isDefault: Bool { self == Self.default }

    public func normalized(for context: SmartShuffleContext) -> SmartShufflePreferences {
        var copy = self
        if context.source == .playlist || context.source == .album || context.source == .artist {
            if playlistOnly { copy.allowExternalDiscovery = false }
        }
        if context.isOffline { copy.allowExternalDiscovery = false }
        return copy
    }
}

extension Double {
    var clamped01: Double {
        guard isFinite else { return 0 }
        return min(max(self, 0), 1)
    }
}
