import Foundation

public enum MIDJMode: String, Sendable, CaseIterable, Identifiable {
    case forYou, discover, favorites, rediscover, deepDiscovery
    case similarSongs, similarArtists, genreExploration, artistExploration
    case energy, chill, focus, throwback, nostalgia, hiddenGems, newReleases
    case forgottenFavorites, libraryExploration, lateNight, morningMix, highEnergy
    case familiar, surprise, journey, continuousMix, custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .forYou: return "For You"
        case .discover: return "Discover"
        case .favorites: return "Favorites"
        case .rediscover: return "Rediscover"
        case .deepDiscovery: return "Deep Discovery"
        case .similarSongs: return "Similar Songs"
        case .similarArtists: return "Similar Artists"
        case .genreExploration: return "Genre Exploration"
        case .artistExploration: return "Artist Exploration"
        case .energy: return "Energy"
        case .chill: return "Chill"
        case .focus: return "Focus"
        case .throwback: return "Throwback"
        case .nostalgia: return "Nostalgia"
        case .hiddenGems: return "Hidden Gems"
        case .newReleases: return "New Releases"
        case .forgottenFavorites: return "Forgotten Favorites"
        case .libraryExploration: return "Library Exploration"
        case .lateNight: return "Late Night"
        case .morningMix: return "Morning Mix"
        case .highEnergy: return "High Energy"
        case .familiar: return "Familiar Music"
        case .surprise: return "Surprise"
        case .journey: return "Musical Journey"
        case .continuousMix: return "Continuous Mix"
        case .custom: return "Custom Instructions"
        }
    }
}

/// Each mode is a real parameter set, not a label: library share, novelty
/// budget, artist diversity, energy target and the ranking objective all change.
public struct DJModeProfile: Sendable, Equatable {
    public var libraryShare: Double
    public var novelty: Double
    public var artistDiversity: Int
    public var energyTarget: Double?
    public var objective: MIRequest.Objective
    public var minimumEnergyJump: Double
    public var explorationBudget: Double

    public static func profile(for mode: MIDJMode) -> DJModeProfile {
        switch mode {
        case .forYou:
            return .init(libraryShare: 0.55, novelty: 0.4, artistDiversity: 2, energyTarget: nil, objective: .forYou, minimumEnergyJump: 0.3, explorationBudget: 0.15)
        case .discover:
            return .init(libraryShare: 0.1, novelty: 0.85, artistDiversity: 2, energyTarget: nil, objective: .discover, minimumEnergyJump: 0.35, explorationBudget: 0.3)
        case .favorites:
            return .init(libraryShare: 1.0, novelty: 0.1, artistDiversity: 2, energyTarget: nil, objective: .favorites, minimumEnergyJump: 0.4, explorationBudget: 0.02)
        case .rediscover:
            return .init(libraryShare: 1.0, novelty: 0.2, artistDiversity: 3, energyTarget: nil, objective: .rediscover, minimumEnergyJump: 0.35, explorationBudget: 0.05)
        case .deepDiscovery:
            return .init(libraryShare: 0.0, novelty: 1.0, artistDiversity: 3, energyTarget: nil, objective: .hiddenGems, minimumEnergyJump: 0.4, explorationBudget: 0.45)
        case .similarSongs:
            return .init(libraryShare: 0.4, novelty: 0.25, artistDiversity: 2, energyTarget: nil, objective: .similarToSeed, minimumEnergyJump: 0.25, explorationBudget: 0.08)
        case .similarArtists:
            return .init(libraryShare: 0.3, novelty: 0.45, artistDiversity: 3, energyTarget: nil, objective: .similarArtist, minimumEnergyJump: 0.3, explorationBudget: 0.15)
        case .genreExploration:
            return .init(libraryShare: 0.35, novelty: 0.55, artistDiversity: 3, energyTarget: nil, objective: .genre, minimumEnergyJump: 0.3, explorationBudget: 0.2)
        case .artistExploration:
            return .init(libraryShare: 0.6, novelty: 0.35, artistDiversity: 3, energyTarget: nil, objective: .similarArtist, minimumEnergyJump: 0.3, explorationBudget: 0.12)
        case .energy:
            return .init(libraryShare: 0.5, novelty: 0.35, artistDiversity: 2, energyTarget: 0.72, objective: .energy, minimumEnergyJump: 0.2, explorationBudget: 0.12)
        case .chill:
            return .init(libraryShare: 0.65, novelty: 0.3, artistDiversity: 2, energyTarget: 0.3, objective: .chill, minimumEnergyJump: 0.15, explorationBudget: 0.08)
        case .focus:
            return .init(libraryShare: 0.7, novelty: 0.2, artistDiversity: 2, energyTarget: 0.4, objective: .focus, minimumEnergyJump: 0.12, explorationBudget: 0.05)
        case .throwback:
            return .init(libraryShare: 0.9, novelty: 0.15, artistDiversity: 3, energyTarget: nil, objective: .throwback, minimumEnergyJump: 0.35, explorationBudget: 0.03)
        case .nostalgia:
            return .init(libraryShare: 1.0, novelty: 0.1, artistDiversity: 2, energyTarget: nil, objective: .rediscover, minimumEnergyJump: 0.4, explorationBudget: 0.02)
        case .hiddenGems:
            return .init(libraryShare: 1.0, novelty: 0.35, artistDiversity: 3, energyTarget: nil, objective: .hiddenGems, minimumEnergyJump: 0.35, explorationBudget: 0.06)
        case .newReleases:
            return .init(libraryShare: 0.15, novelty: 0.9, artistDiversity: 2, energyTarget: nil, objective: .discover, minimumEnergyJump: 0.35, explorationBudget: 0.35)
        case .forgottenFavorites:
            return .init(libraryShare: 1.0, novelty: 0.1, artistDiversity: 3, energyTarget: nil, objective: .rediscover, minimumEnergyJump: 0.35, explorationBudget: 0.02)
        case .libraryExploration:
            return .init(libraryShare: 1.0, novelty: 0.5, artistDiversity: 3, energyTarget: nil, objective: .library, minimumEnergyJump: 0.35, explorationBudget: 0.1)
        case .lateNight:
            return .init(libraryShare: 0.7, novelty: 0.3, artistDiversity: 2, energyTarget: 0.28, objective: .lateNight, minimumEnergyJump: 0.15, explorationBudget: 0.08)
        case .morningMix:
            return .init(libraryShare: 0.75, novelty: 0.25, artistDiversity: 2, energyTarget: 0.55, objective: .morning, minimumEnergyJump: 0.2, explorationBudget: 0.06)
        case .highEnergy:
            return .init(libraryShare: 0.4, novelty: 0.5, artistDiversity: 2, energyTarget: 0.9, objective: .energy, minimumEnergyJump: 0.2, explorationBudget: 0.2)
        case .familiar:
            return .init(libraryShare: 1.0, novelty: 0.05, artistDiversity: 2, energyTarget: nil, objective: .familiar, minimumEnergyJump: 0.4, explorationBudget: 0.01)
        case .surprise:
            return .init(libraryShare: 0.05, novelty: 1.0, artistDiversity: 4, energyTarget: nil, objective: .surprise, minimumEnergyJump: 0.6, explorationBudget: 0.5)
        case .journey:
            return .init(libraryShare: 0.5, novelty: 0.45, artistDiversity: 3, energyTarget: nil, objective: .journey, minimumEnergyJump: 0.18, explorationBudget: 0.18)
        case .continuousMix:
            return .init(libraryShare: 0.6, novelty: 0.3, artistDiversity: 2, energyTarget: nil, objective: .forYou, minimumEnergyJump: 0.12, explorationBudget: 0.1)
        case .custom:
            return .init(libraryShare: 0.5, novelty: 0.4, artistDiversity: 2, energyTarget: nil, objective: .forYou, minimumEnergyJump: 0.3, explorationBudget: 0.15)
        }
    }
}

/// Deterministic, local interpretation of a spoken or typed DJ instruction.
public struct DJSteer: Sendable, Equatable {
    public enum Action: String, Sendable {
        case none, moreLikeThis, somethingDifferent, keepEnergy, moreEnergy, lessEnergy
        case introduceNewArtists, moreFamiliar, blockCurrentArtist, olderSongs, replayedMusic
    }
    public var action: Action
    public var text: String

    public var isActionable: Bool { action != .none }
}

final class DJIntentEngine {
    func parse(_ text: String) -> DJSteer {
        let normalized = MIKey.normalize(text)
        func has(_ phrases: [String]) -> Bool { phrases.contains { normalized.contains($0) } }
        let action: DJSteer.Action
        if has(["stop playing this artist", "no more of this artist", "skip this artist", "never play this artist"]) {
            action = .blockCurrentArtist
        } else if has(["more like this", "same vibe", "keep this going", "more of the same"]) {
            action = .moreLikeThis
        } else if has(["make it more energetic", "more energy", "faster", "harder", "louder"]) {
            action = .moreEnergy
        } else if has(["calmer", "make it calmer", "slow it down", "quieter", "less energy"]) {
            action = .lessEnergy
        } else if has(["keep the same energy", "keep energy", "same energy level"]) {
            action = .keepEnergy
        } else if has(["new artists", "introduce some new", "artists i do not know", "artists i don t know"]) {
            action = .introduceNewArtists
        } else if has(["older songs", "used to enjoy", "back in the day", "throwback"]) {
            action = .olderSongs
        } else if has(["familiar", "favorites", "songs i love"]) {
            action = .moreFamiliar
        } else if has(["frequently replay", "on repeat", "most played"]) {
            action = .replayedMusic
        } else if has(["something different", "change it up", "surprise me", "anything else"]) {
            action = .somethingDifferent
        } else {
            action = .none
        }
        return DJSteer(action: action, text: text)
    }
}

/// Keeps energy transitions musical instead of jumping.
final class DJEnergyProgressionEngine {
    func curve(from start: Double, target: Double?, count: Int) -> [Double] {
        guard count > 0 else { return [] }
        guard let target else { return [Double](repeating: start, count: count) }
        var values: [Double] = []
        values.reserveCapacity(count)
        for step in 0..<count {
            let progress = Double(step + 1) / Double(count)
            // Ease toward the target; never overshoot.
            values.append(start + (target - start) * min(1, progress * 1.15))
        }
        return values
    }

    func reorder(_ items: [MIRankedItem], curve: [Double], maxJump: Double) -> [MIRankedItem] {
        guard items.count > 1 else { return items }
        var remaining = items
        var ordered: [MIRankedItem] = []
        var currentEnergy = remaining.first?.item.energy ?? 0.5
        while !remaining.isEmpty {
            let target = curve[min(ordered.count, max(0, curve.count - 1))]
            var bestIndex = 0
            var bestCost = Double.greatestFiniteMagnitude
            for (offset, entry) in remaining.enumerated() {
                let energy = entry.item.energy ?? currentEnergy
                let jump = abs(energy - currentEnergy)
                let distance = abs(energy - target)
                let penalty = jump > maxJump ? (jump - maxJump) * 3 : 0
                let cost = distance + penalty - entry.score * 0.05
                if cost < bestCost { bestCost = cost; bestIndex = offset }
            }
            let chosen = remaining.remove(at: bestIndex)
            ordered.append(chosen)
            currentEnergy = chosen.item.energy ?? currentEnergy
        }
        return ordered
    }
}

/// Avoids repeats and artist fatigue within one DJ session.
final class DJSessionMemoryEngine {
    private var playedItems: [String] = []
    private var artistCounts: [String: Int] = [:]
    private let limit = 120

    func register(_ item: MIMusicItem) {
        playedItems.append(item.id)
        artistCounts[item.artistKey, default: 0] += 1
        if playedItems.count > limit { playedItems.removeFirst(playedItems.count - limit) }
    }

    func admits(_ item: MIMusicItem, maxPerArtist: Int) -> Bool {
        if playedItems.contains(item.id) { return false }
        return artistCounts[item.artistKey, default: 0] < maxPerArtist
    }

    func wipe() {
        playedItems.removeAll()
        artistCounts.removeAll()
    }
}

/// Turns a skip streak into one of four bounded reactions.
final class DJRecoveryEngine {
    enum Reaction: String, Sendable {
        case hold, coolDown, changeDirection, reduceNovelty
    }

    func reaction(skipStreak: Int, momentum: Double) -> Reaction {
        if skipStreak >= 4 { return .changeDirection }
        if skipStreak == 3 { return .reduceNovelty }
        if skipStreak == 2 { return .coolDown }
        return .hold
    }
}

/// Explains a pick using only facts the app has.
final class DJNarrativeEngine {
    func line(for pick: MIRankedItem, previous: MIMusicItem?) -> String? {
        if let reason = pick.reasons.first {
            return "\(pick.item.title) — \(reason.lowercased())."
        }
        if let previous, previous.artistKey == pick.item.artistKey {
            return "More from \(pick.item.artist)."
        }
        return nil
    }
}

public struct DJSegment: Sendable {
    public var mode: MIDJMode
    public var picks: [MIRankedItem]
    public var narrative: String?
    public var steer: DJSteer
    public var recovery: String
}

extension MusicIntelligence {
    /// Builds one DJ segment. The queue is ranked by the shared intelligence
    /// pipeline, then reordered along a bounded energy curve.
    public func rankDJ(
        mode: MIDJMode,
        instruction: String? = nil,
        pool: [MIMusicItem]? = nil,
        libraryIDs: Set<String> = [],
        limit: Int = 20,
        context: MIContext = .now()
    ) -> DJSegment {
        let profile = DJModeProfile.profile(for: mode)
        let steer = instruction.map { DJIntentEngine().parse($0) } ?? DJSteer(action: .none, text: "")
        if steer.action == .blockCurrentArtist, let anchorID = sessionAnchorID, let anchor = catalogueItem(anchorID) {
            blockArtist(anchor.artistKey)
        }
        var request = MIRequest(
            objective: profile.objective,
            limit: max(limit * 2, limit),
            context: context,
            seed: nil,
            libraryOnly: profile.libraryShare >= 0.99,
            novelty: profile.novelty,
            artistDiversity: profile.artistDiversity,
            explorationBudget: profile.explorationBudget
        )
        if steer.action == .moreLikeThis, let anchorID = sessionAnchorID {
            request.seed = catalogueItem(anchorID)
        }
        if steer.action == .introduceNewArtists { request.novelty = min(1, profile.novelty + 0.3) }
        if steer.action == .moreFamiliar { request.novelty = max(0, profile.novelty - 0.25) }
        if steer.action == .somethingDifferent { request.novelty = min(1, profile.novelty + 0.2) }

        let ranked = rank(request, pool: pool, libraryIDs: libraryIDs)
        guard !ranked.isEmpty else {
            return DJSegment(mode: mode, picks: [], narrative: nil, steer: steer, recovery: "hold")
        }
        // No repeats inside one DJ session, and no artist fatigue. If the pool is
        // too small the rest of the ranking is used rather than a short segment.
        var admissible = ranked.filter { pick in
            djMemory.admits(pick.item, maxPerArtist: profile.artistDiversity)
        }
        if admissible.count < min(limit, ranked.count) {
            let chosen = Set(admissible.map(\.item.id))
            admissible.append(contentsOf: ranked.filter { !chosen.contains($0.item.id) })
        }
        let candidates = Array(admissible.prefix(max(ranked.count, limit)))
        let startEnergy = candidates.first?.item.energy ?? 0.5
        var target = profile.energyTarget
        if steer.action == .moreEnergy { target = min(1, (target ?? startEnergy) + 0.2) }
        if steer.action == .lessEnergy { target = max(0, (target ?? startEnergy) - 0.2) }
        if steer.action == .keepEnergy { target = startEnergy }
        let curve = DJEnergyProgressionEngine().curve(from: startEnergy, target: target, count: min(limit, candidates.count))
        var picks = DJEnergyProgressionEngine().reorder(candidates, curve: curve, maxJump: profile.minimumEnergyJump)
        picks = Array(picks.prefix(limit))
        for pick in picks { djMemory.register(pick.item) }
        let snapshot = sessionSnapshot()
        let recovery = DJRecoveryEngine().reaction(skipStreak: snapshot.skipStreak, momentum: snapshot.momentum).rawValue
        let narrative = DJNarrativeEngine().line(
            for: picks.first ?? candidates[0],
            previous: sessionAnchorID.flatMap { catalogueItem($0) }
        )
        return DJSegment(mode: mode, picks: picks, narrative: narrative, steer: steer, recovery: recovery)
    }
}
