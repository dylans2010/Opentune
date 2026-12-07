import Foundation

/// Account-level Smart Shuffle choices. These are preferences, not the current
/// shuffle selection: `ShuffleMode` decides whether Smart Shuffle is active on
/// this device right now.
public struct SmartShufflePreferences: Codable, Hashable, Sendable {
    /// 0 = lean toward favourites, 1 = lean toward music outside the usual rotation.
    public var discovery: Double
    /// 0 = off, 1 = strongly resurface music that has not been played in a while.
    public var rediscovery: Double
    /// How many different artists should appear within a short run.
    public var artistDiversity: Int
    /// How many different genres should appear within a short run.
    public var genreDiversity: Int
    /// Hours a played or skipped song stays de-prioritised (0 disables the cooldown).
    public var repetitionWindow: Double
    /// How strongly beat, energy and loudness continuity steer the order.
    public var transitionCompatibility: Double
    /// How much the current sitting may adjust familiarity and diversity.
    public var sessionAdaptation: Double
    /// Shuffling a playlist stays inside that playlist, whatever discovery says.
    public var playlistOnly: Bool
    /// Allow related music from outside the current list to be suggested.
    public var allowExternalDiscovery: Bool
    /// Keep recently played songs out of the early part of a session.
    public var avoidRecentlyPlayed: Bool
    /// Respect the explicit-content restriction for generated songs.
    public var allowExplicit: Bool
    /// Only use downloaded/local recordings, even when online.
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

    /// Discovery is never allowed to leave a playlist the user chose, and an
    /// offline device cannot rely on external recommendations at all.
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
