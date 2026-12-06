import Combine
import Foundation
@preconcurrency import FirebaseFirestore

// MARK: - Blend Compatibility Breakdown

/// Transparent, mathematically grounded compatibility breakdown across Blend participants.
///
/// Compatibility Formula:
/// For every unique unordered pair of participants `(A, B)`:
/// - `artistOverlap(A, B) = 0.5 * Jaccard(artists_A, artists_B) + 0.5 * CosineSimilarity(norm(artists_A), norm(artists_B))`
/// - `genreOverlap(A, B)  = 0.5 * Jaccard(genres_A, genres_B)  + 0.5 * CosineSimilarity(norm(genres_A), norm(genres_B))`
/// - `audioAffinity(A, B)` averages available audio feature similarities:
///   - Energy affinity: `1.0 - min(1.0, |energy_A - energy_B|)`
///   - Tempo affinity:  `1.0 - min(1.0, |bpm_A - bpm_B| / 120.0)`
///   - Mood cosine:     `CosineSimilarity(norm(moods_A), norm(moods_B))`
///
/// Pairwise scores are averaged across all pairs. The final 0–100 score weights available
/// dimensions (`0.45` artist, `0.35` genre, `0.20` audio), re-normalizing the denominator
/// if a dimension has no data so missing metadata never fabricates a score.
public struct BlendCompatibilityBreakdown: Codable, Sendable, Hashable {
    /// Overall compatibility score in `0.0...100.0`.
    public var compatibilityScore: Double
    /// Overall compatibility score normalized to `0.0...1.0`.
    public var normalizedScore: Double
    /// Artist overlap sub-score in `0.0...100.0`.
    public var artistOverlapScore: Double
    /// Genre overlap sub-score in `0.0...100.0`.
    public var genreOverlapScore: Double
    /// Audio feature & mood affinity sub-score in `0.0...100.0`.
    public var audioAffinityScore: Double
    /// Shared artists ordered by combined normalized affinity.
    public var sharedArtists: [String]
    /// Shared genres ordered by combined normalized affinity.
    public var sharedGenres: [String]
    /// Shared top track IDs present in two or more participants' taste summaries.
    public var sharedTrackIds: [String]
    /// Grounded human-readable summary derived strictly from the computed overlap.
    public var summaryText: String
    /// Timestamp when this breakdown was computed.
    public var computedAt: Date

    public init(
        compatibilityScore: Double,
        artistOverlapScore: Double,
        genreOverlapScore: Double,
        audioAffinityScore: Double,
        sharedArtists: [String],
        sharedGenres: [String],
        sharedTrackIds: [String],
        summaryText: String,
        computedAt: Date = Date()
    ) {
        let clamped = min(100.0, max(0.0, compatibilityScore))
        self.compatibilityScore = clamped
        self.normalizedScore = clamped / 100.0
        self.artistOverlapScore = min(100.0, max(0.0, artistOverlapScore))
        self.genreOverlapScore = min(100.0, max(0.0, genreOverlapScore))
        self.audioAffinityScore = min(100.0, max(0.0, audioAffinityScore))
        self.sharedArtists = sharedArtists
        self.sharedGenres = sharedGenres
        self.sharedTrackIds = sharedTrackIds
        self.summaryText = summaryText
        self.computedAt = computedAt
    }

    /// Converts this detailed breakdown to the persisted `BlendCompatibilityReport`.
    public func toReport() -> BlendCompatibilityReport {
        BlendCompatibilityReport(
            score: normalizedScore,
            sharedGenres: sharedGenres,
            sharedArtists: sharedArtists,
            sharedTrackIds: sharedTrackIds,
            summaryText: summaryText,
            computedAt: computedAt
        )
    }
}

// MARK: - Pure Blend Calculator

/// Pure, deterministic, testable algorithms for Blend compatibility scoring and fair
/// multi-user playlist selection.
public enum BlendCalculator: Sendable {

    /// Configuration controlling Blend track selection fairness and diversity.
    public struct SelectionOptions: Sendable, Hashable {
        public var targetCount: Int
        /// Controls proportion and boost for novel discovery tracks (`0.0...1.0`).
        public var discoveryIntensity: Double
        /// Controls preference for shared/familiar tracks vs distinct listener picks (`0.0...1.0`).
        public var familiarityBalance: Double
        /// Maximum number of tracks allowed from the same artist in the output playlist.
        public var maxTracksPerArtist: Int

        public init(
            targetCount: Int = 30,
            discoveryIntensity: Double = 0.35,
            familiarityBalance: Double = 0.65,
            maxTracksPerArtist: Int = 2
        ) {
            self.targetCount = max(1, targetCount)
            self.discoveryIntensity = min(1.0, max(0.0, discoveryIntensity))
            self.familiarityBalance = min(1.0, max(0.0, familiarityBalance))
            self.maxTracksPerArtist = max(1, maxTracksPerArtist)
        }
    }

    // MARK: - Compatibility Calculation

    /// Computes a transparent, mathematically grounded compatibility breakdown (0–100)
    /// across the provided `SocialTasteSummary` records.
    public static func computeCompatibility(
        for summaries: [SocialTasteSummary],
        now: Date = Date()
    ) -> BlendCompatibilityBreakdown {
        guard summaries.count >= 2 else {
            return BlendCompatibilityBreakdown(
                compatibilityScore: 0,
                artistOverlapScore: 0,
                genreOverlapScore: 0,
                audioAffinityScore: 0,
                sharedArtists: [],
                sharedGenres: [],
                sharedTrackIds: [],
                summaryText: "Add at least two listeners with taste profiles to compute compatibility.",
                computedAt: now
            )
        }

        // Canonicalize casing while keeping human-readable display names.
        var artistDisplayNames: [String: String] = [:]
        var genreDisplayNames: [String: String] = [:]

        let normalizedArtists: [[String: Double]] = summaries.map { summary in
            normalizeVector(summary.topArtists, displayNames: &artistDisplayNames)
        }
        let normalizedGenres: [[String: Double]] = summaries.map { summary in
            normalizeVector(summary.topGenres, displayNames: &genreDisplayNames)
        }
        let normalizedMoods: [[String: Double]] = summaries.map { summary in
            var ignored: [String: String] = [:]
            return normalizeVector(summary.moodWeights, displayNames: &ignored)
        }

        var artistPairScores: [Double] = []
        var genrePairScores: [Double] = []
        var audioPairScores: [Double] = []

        for i in 0..<summaries.count {
            for j in (i + 1)..<summaries.count {
                if !normalizedArtists[i].isEmpty || !normalizedArtists[j].isEmpty {
                    let jaccard = jaccardSimilarity(Set(normalizedArtists[i].keys), Set(normalizedArtists[j].keys))
                    let cosine = cosineSimilarity(normalizedArtists[i], normalizedArtists[j])
                    artistPairScores.append(0.5 * jaccard + 0.5 * cosine)
                }

                if !normalizedGenres[i].isEmpty || !normalizedGenres[j].isEmpty {
                    let jaccard = jaccardSimilarity(Set(normalizedGenres[i].keys), Set(normalizedGenres[j].keys))
                    let cosine = cosineSimilarity(normalizedGenres[i], normalizedGenres[j])
                    genrePairScores.append(0.5 * jaccard + 0.5 * cosine)
                }

                if let audioSim = pairwiseAudioAffinity(
                    lhs: summaries[i],
                    rhs: summaries[j],
                    lhsMoods: normalizedMoods[i],
                    rhsMoods: normalizedMoods[j]
                ) {
                    audioPairScores.append(audioSim)
                }
            }
        }

        let avgArtist = average(artistPairScores)
        let avgGenre = average(genrePairScores)
        let avgAudio = average(audioPairScores)

        var weightedSum = 0.0
        var totalWeight = 0.0
        if !artistPairScores.isEmpty {
            weightedSum += avgArtist * 0.45
            totalWeight += 0.45
        }
        if !genrePairScores.isEmpty {
            weightedSum += avgGenre * 0.35
            totalWeight += 0.35
        }
        if !audioPairScores.isEmpty {
            weightedSum += avgAudio * 0.20
            totalWeight += 0.20
        }

        let overallNormalized = totalWeight > 0 ? (weightedSum / totalWeight) : 0.0
        let sharedArtists = rankSharedKeys(in: normalizedArtists, displayNames: artistDisplayNames, limit: 10)
        let sharedGenres = rankSharedKeys(in: normalizedGenres, displayNames: genreDisplayNames, limit: 8)
        let sharedTrackIds = rankSharedTracks(in: summaries, limit: 15)

        let overallScore = (overallNormalized * 100.0).rounded()
        let summaryText = buildCompatibilitySummary(
            score: overallScore,
            sharedArtists: sharedArtists,
            sharedGenres: sharedGenres,
            participantCount: summaries.count
        )

        return BlendCompatibilityBreakdown(
            compatibilityScore: overallScore,
            artistOverlapScore: (avgArtist * 100.0).rounded(),
            genreOverlapScore: (avgGenre * 100.0).rounded(),
            audioAffinityScore: (avgAudio * 100.0).rounded(),
            sharedArtists: sharedArtists,
            sharedGenres: sharedGenres,
            sharedTrackIds: sharedTrackIds,
            summaryText: summaryText,
            computedAt: now
        )
    }

    // MARK: - Fair Multi-User Track Selection & Interleaving

    /// Selects and fairly interleaves candidate tracks across participants so no single
    /// high-volume listener dominates, while enforcing artist diversity, respecting
    /// `discoveryIntensity` and `familiarityBalance`, and attaching grounded explanations.
    public static func selectTracks(
        candidates: [SocialRecommendedTrack],
        participants: [SocialTasteSummary],
        options: SelectionOptions = SelectionOptions()
    ) -> [SocialRecommendedTrack] {
        guard !candidates.isEmpty else { return [] }

        // Deduplicate candidates by track ID, merging contributor lists and keeping highest base score.
        var dedupedById: [String: SocialRecommendedTrack] = [:]
        for candidate in candidates {
            if var existing = dedupedById[candidate.track.id] {
                let mergedContributors = Array(Set(existing.contributorUserIds + candidate.contributorUserIds)).sorted()
                existing.contributorUserIds = mergedContributors
                existing.score = max(existing.score, candidate.score)
                existing.isDiscovery = existing.isDiscovery && candidate.isDiscovery
                if existing.reason == nil { existing.reason = candidate.reason }
                dedupedById[candidate.track.id] = existing
            } else {
                dedupedById[candidate.track.id] = candidate
            }
        }

        let participantIds = participants.map(\.userId).filter { !$0.isEmpty }
        var artistNames: [String: String] = [:]
        let normalizedArtistMaps: [String: [String: Double]] = Dictionary(
            uniqueKeysWithValues: participants.map { summary in
                (summary.userId, normalizeVector(summary.topArtists, displayNames: &artistNames))
            }
        )
        let topTrackSets: [String: Set<String>] = Dictionary(
            uniqueKeysWithValues: participants.map { ($0.userId, Set($0.topTrackIds)) }
        )

        // Score every candidate using normalized per-participant weights so volume never biases output.
        struct ScoredCandidate {
            var track: SocialRecommendedTrack
            var adjustedScore: Double
            var primaryOwner: String?
            var matchedParticipants: [String]
            var normalizedArtistKey: String
        }

        let scored: [ScoredCandidate] = dedupedById.values.map { item in
            let artistKey = canonicalKey(item.track.artist)
            var matchedUsers: [String] = []
            var strongestUser: String?
            var strongestAffinity = -1.0
            var totalNormalizedAffinity = 0.0

            for summary in participants {
                let uid = summary.userId
                let artistAffinity = normalizedArtistMaps[uid]?[artistKey] ?? 0.0
                let trackMatchBonus = (topTrackSets[uid]?.contains(item.track.id) == true) ? 0.5 : 0.0
                let explicitContributorBonus = item.contributorUserIds.contains(uid) ? 0.25 : 0.0
                let userAffinity = artistAffinity + trackMatchBonus + explicitContributorBonus

                if userAffinity > 0 {
                    matchedUsers.append(uid)
                    totalNormalizedAffinity += min(1.0, userAffinity)
                    if userAffinity > strongestAffinity {
                        strongestAffinity = userAffinity
                        strongestUser = uid
                    }
                }
            }

            if matchedUsers.isEmpty && !item.contributorUserIds.isEmpty {
                matchedUsers = item.contributorUserIds
                strongestUser = item.contributorUserIds.first
            }

            let overlapFraction = participants.isEmpty
                ? 0.0
                : Double(matchedUsers.count) / Double(participants.count)

            let discoveryBoost = item.isDiscovery
                ? (0.35 * options.discoveryIntensity)
                : (0.20 * (1.0 - options.discoveryIntensity))

            let familiarityBoost = overlapFraction * 0.40 * options.familiarityBalance
                + (totalNormalizedAffinity / Double(max(1, participants.count))) * 0.25

            let adjusted = item.score + discoveryBoost + familiarityBoost

            var annotated = item
            if !matchedUsers.isEmpty {
                annotated.contributorUserIds = Array(Set(matchedUsers)).sorted()
            }
            annotated.reason = buildTrackExplanation(
                track: annotated,
                matchedParticipantCount: matchedUsers.count,
                totalParticipants: participants.count,
                artistOverlap: overlapFraction > 0.5
            )

            return ScoredCandidate(
                track: annotated,
                adjustedScore: adjusted,
                primaryOwner: strongestUser,
                matchedParticipants: matchedUsers,
                normalizedArtistKey: artistKey
            )
        }

        // Partition into per-participant buckets plus a shared/discovery pool for fair interleaving.
        var buckets: [String: [ScoredCandidate]] = [:]
        var sharedBucket: [ScoredCandidate] = []

        for entry in scored.sorted(by: { $0.adjustedScore > $1.adjustedScore }) {
            if entry.matchedParticipants.count >= 2 && participants.count >= 2 {
                sharedBucket.append(entry)
            } else if let owner = entry.primaryOwner {
                buckets[owner, default: []].append(entry)
            } else {
                sharedBucket.append(entry)
            }
        }

        let targetDiscoveryCount = Int((Double(options.targetCount) * options.discoveryIntensity).rounded())
        var selected: [SocialRecommendedTrack] = []
        var usedTrackIds: Set<String> = []
        var artistCounts: [String: Int] = [:]
        var participantContributionCounts: [String: Int] = Dictionary(
            uniqueKeysWithValues: participantIds.map { ($0, 0) }
        )
        var selectedDiscoveryCount = 0
        var lastArtistKey: String?

        func canAccept(_ candidate: ScoredCandidate, relaxBackToBack: Bool) -> Bool {
            guard !usedTrackIds.contains(candidate.track.id) else { return false }
            let countForArtist = artistCounts[candidate.normalizedArtistKey, default: 0]
            guard countForArtist < options.maxTracksPerArtist else { return false }
            if !relaxBackToBack, let lastArtistKey, !candidate.normalizedArtistKey.isEmpty,
               candidate.normalizedArtistKey == lastArtistKey {
                return false
            }
            return true
        }

        func commit(_ candidate: ScoredCandidate) {
            selected.append(candidate.track)
            usedTrackIds.insert(candidate.track.id)
            if !candidate.normalizedArtistKey.isEmpty {
                artistCounts[candidate.normalizedArtistKey, default: 0] += 1
                lastArtistKey = candidate.normalizedArtistKey
            }
            if candidate.track.isDiscovery {
                selectedDiscoveryCount += 1
            }
            for uid in candidate.matchedParticipants {
                participantContributionCounts[uid, default: 0] += 1
            }
        }

        // Deficit-based fair interleaving loop:
        // Alternates shared bridge tracks with the currently least-represented participant's top pick.
        var turn = 0
        let maxIterations = options.targetCount * 4
        var iterations = 0

        while selected.count < options.targetCount && iterations < maxIterations {
            iterations += 1
            let preferDiscovery = selectedDiscoveryCount < targetDiscoveryCount && (turn % 3 == 2)
            let trySharedFirst = (turn % 3 == 0) && !sharedBucket.isEmpty
            turn += 1

            if trySharedFirst {
                if let pick = popBest(from: &sharedBucket, preferDiscovery: preferDiscovery, isDiscovery: { $0.track.isDiscovery }, filter: { canAccept($0, relaxBackToBack: false) }) {
                    commit(pick)
                    continue
                }
            }

            // Pick the participant with the fewest contributed tracks so far (stable tie-break by ID).
            let orderedParticipants = participantIds.sorted { lhs, rhs in
                let lc = participantContributionCounts[lhs, default: 0]
                let rc = participantContributionCounts[rhs, default: 0]
                if lc != rc { return lc < rc }
                return lhs < rhs
            }

            var picked = false
            for uid in orderedParticipants {
                if var list = buckets[uid],
                   let pick = popBest(from: &list, preferDiscovery: preferDiscovery, isDiscovery: { $0.track.isDiscovery }, filter: { canAccept($0, relaxBackToBack: false) }) {
                    buckets[uid] = list
                    commit(pick)
                    picked = true
                    break
                }
            }
            if picked { continue }

            // Fallback to shared bucket, then relaxed back-to-back constraint across all remaining candidates.
            if let pick = popBest(from: &sharedBucket, preferDiscovery: preferDiscovery, isDiscovery: { $0.track.isDiscovery }, filter: { canAccept($0, relaxBackToBack: false) }) {
                commit(pick)
                continue
            }

            var relaxedPick: ScoredCandidate?
            for uid in orderedParticipants {
                if var list = buckets[uid],
                   let pick = popBest(from: &list, preferDiscovery: preferDiscovery, isDiscovery: { $0.track.isDiscovery }, filter: { canAccept($0, relaxBackToBack: true) }) {
                    buckets[uid] = list
                    relaxedPick = pick
                    break
                }
            }
            if let relaxedPick {
                commit(relaxedPick)
                continue
            }

            if let pick = popBest(from: &sharedBucket, preferDiscovery: preferDiscovery, isDiscovery: { $0.track.isDiscovery }, filter: { canAccept($0, relaxBackToBack: true) }) {
                commit(pick)
                continue
            }

            break
        }

        return selected
    }

    // MARK: - Math & Explanation Helpers

    private static func canonicalKey(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// L1-normalizes a weight dictionary so total listening volume never skews similarity or fairness.
    private static func normalizeVector(
        _ raw: [String: Double],
        displayNames: inout [String: String]
    ) -> [String: Double] {
        var cleaned: [String: Double] = [:]
        var sum = 0.0
        for (key, value) in raw where value > 0 && value.isFinite {
            let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let canonical = trimmed.lowercased()
            if displayNames[canonical] == nil {
                displayNames[canonical] = trimmed
            }
            cleaned[canonical, default: 0] += value
            sum += value
        }
        guard sum > 0 else { return [:] }
        return cleaned.mapValues { $0 / sum }
    }

    private static func jaccardSimilarity(_ a: Set<String>, _ b: Set<String>) -> Double {
        let unionCount = a.union(b).count
        guard unionCount > 0 else { return 0 }
        return Double(a.intersection(b).count) / Double(unionCount)
    }

    private static func cosineSimilarity(_ a: [String: Double], _ b: [String: Double]) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var dot = 0.0
        for (key, av) in a {
            if let bv = b[key] {
                dot += av * bv
            }
        }
        let magA = sqrt(a.values.reduce(0.0) { $0 + $1 * $1 })
        let magB = sqrt(b.values.reduce(0.0) { $0 + $1 * $1 })
        guard magA > 0, magB > 0 else { return 0 }
        return min(1.0, max(0.0, dot / (magA * magB)))
    }

    private static func pairwiseAudioAffinity(
        lhs: SocialTasteSummary,
        rhs: SocialTasteSummary,
        lhsMoods: [String: Double],
        rhsMoods: [String: Double]
    ) -> Double? {
        var components: [Double] = []
        if let e1 = lhs.averageEnergy, let e2 = rhs.averageEnergy {
            components.append(1.0 - min(1.0, abs(e1 - e2)))
        }
        if let t1 = lhs.averageTempoBPM, let t2 = rhs.averageTempoBPM {
            components.append(1.0 - min(1.0, abs(t1 - t2) / 120.0))
        }
        if !lhsMoods.isEmpty && !rhsMoods.isEmpty {
            components.append(cosineSimilarity(lhsMoods, rhsMoods))
        }
        guard !components.isEmpty else { return nil }
        return average(components)
    }

    private static func average(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        return values.reduce(0, +) / Double(values.count)
    }

    private static func rankSharedKeys(
        in vectors: [[String: Double]],
        displayNames: [String: String],
        limit: Int
    ) -> [String] {
        var presenceCounts: [String: Int] = [:]
        var weightSums: [String: Double] = [:]
        for vector in vectors {
            for (key, weight) in vector {
                presenceCounts[key, default: 0] += 1
                weightSums[key, default: 0] += weight
            }
        }
        return presenceCounts
            .filter { $0.value >= 2 }
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return (weightSums[lhs.key] ?? 0) > (weightSums[rhs.key] ?? 0)
            }
            .prefix(limit)
            .compactMap { displayNames[$0.key] ?? $0.key }
    }

    private static func rankSharedTracks(in summaries: [SocialTasteSummary], limit: Int) -> [String] {
        var counts: [String: Int] = [:]
        for summary in summaries {
            for id in Set(summary.topTrackIds) {
                counts[id, default: 0] += 1
            }
        }
        return counts
            .filter { $0.value >= 2 }
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .prefix(limit)
            .map(\.key)
    }

    private static func buildCompatibilitySummary(
        score: Double,
        sharedArtists: [String],
        sharedGenres: [String],
        participantCount: Int
    ) -> String {
        let intScore = Int(score.rounded())
        if let topArtist = sharedArtists.first, let topGenre = sharedGenres.first {
            return "\(intScore)% taste match across \(participantCount) listeners, anchored by \(topArtist) and \(topGenre)."
        } else if let topArtist = sharedArtists.first {
            return "\(intScore)% taste match across \(participantCount) listeners with shared love for \(topArtist)."
        } else if let topGenre = sharedGenres.first {
            return "\(intScore)% taste match across \(participantCount) listeners with shared \(topGenre) roots."
        }
        return "\(intScore)% taste match across \(participantCount) listeners — plenty of room to discover new music together."
    }

    private static func buildTrackExplanation(
        track: SocialRecommendedTrack,
        matchedParticipantCount: Int,
        totalParticipants: Int,
        artistOverlap: Bool
    ) -> String {
        if let existing = track.reason, !existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return existing
        }
        if track.isDiscovery {
            if matchedParticipantCount >= 2 {
                return "Fresh discovery bridging \(matchedParticipantCount) listeners' tastes"
            }
            return "New discovery selected for your group's shared sound"
        }
        if matchedParticipantCount >= 2 && totalParticipants >= 2 {
            if artistOverlap && !track.track.artist.isEmpty {
                return "Shared favorite artist: \(track.track.artist)"
            }
            return "Matches \(matchedParticipantCount) of \(totalParticipants) listeners"
        }
        if !track.track.artist.isEmpty {
            return "Curated from \(track.track.artist) for balanced group rotation"
        }
        return "Balanced pick for your Blend"
    }

    private static func popBest<T>(
        from array: inout [T],
        preferDiscovery: Bool,
        isDiscovery: (T) -> Bool,
        filter: (T) -> Bool
    ) -> T? {
        if preferDiscovery,
           let idx = array.firstIndex(where: { isDiscovery($0) && filter($0) }) {
            return array.remove(at: idx)
        }
        if let idx = array.firstIndex(where: filter) {
            return array.remove(at: idx)
        }
        return nil
    }
}

// MARK: - Blend Service

/// Manages multi-user Blend sessions, privacy-preserving taste summary syncing,
/// invitations, playlist refresh, and local library export.
@MainActor
public final class BlendService: ObservableObject {
    @Published public private(set) var blends: [BlendSession] = []
    @Published public private(set) var pendingInvitations: [SocialInvitation] = []
    @Published public private(set) var latestBreakdowns: [String: BlendCompatibilityBreakdown] = [:]
    @Published public private(set) var isBusy: Bool = false

    private let bootstrap: FirebaseBootstrap
    private let authService: SocialAuthService
    private let listenerRegistry: ListenerRegistry
    private let diagnostics: SocialDiagnostics
    private let retryPolicy: RetryPolicy
    private var recommendationBridge: (any SocialRecommendationBridge)?
    private var libraryBridge: (any SocialLibraryBridge)?

    private static let blendsCollection = "blends"
    private static let membersSubcollection = "members"
    private static let invitationsCollection = "invitations"
    private static let blendsScope = "foreground:blends"
    private static let invitationsScope = "foreground:blendInvitations"

    public init(
        bootstrap: FirebaseBootstrap = .shared,
        authService: SocialAuthService,
        listenerRegistry: ListenerRegistry,
        diagnostics: SocialDiagnostics = .shared,
        retryPolicy: RetryPolicy = .default,
        recommendationBridge: (any SocialRecommendationBridge)? = nil,
        libraryBridge: (any SocialLibraryBridge)? = nil
    ) {
        self.bootstrap = bootstrap
        self.authService = authService
        self.listenerRegistry = listenerRegistry
        self.diagnostics = diagnostics
        self.retryPolicy = retryPolicy
        self.recommendationBridge = recommendationBridge
        self.libraryBridge = libraryBridge
    }

    public convenience init(ecosystem: SocialEcosystem) {
        self.init(
            bootstrap: ecosystem.bootstrap,
            authService: ecosystem.authService,
            listenerRegistry: ecosystem.listenerRegistry,
            diagnostics: ecosystem.diagnostics,
            retryPolicy: ecosystem.retryPolicy,
            recommendationBridge: ecosystem.bridges.recommendation,
            libraryBridge: ecosystem.bridges.library
        )
    }

    /// Updates host bridges when they become available lazily.
    public func updateBridges(
        recommendation: (any SocialRecommendationBridge)?,
        library: (any SocialLibraryBridge)?
    ) {
        self.recommendationBridge = recommendation
        self.libraryBridge = library
    }

    // MARK: - Blend Lifecycle

    /// Creates a new Blend session, syncs ONLY the current user's minimal taste summary
    /// to `blends/{blendID}/members/{uid}`, and dispatches invitations to invited friends.
    public func createBlend(
        title: String,
        invitedUserIds: [String] = []
    ) async throws -> BlendSession {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let db = try bootstrap.firestore()
        let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedTitle.isEmpty else {
            throw SocialError.invalidPayload("Blend title cannot be empty.")
        }

        isBusy = true
        defer { isBusy = false }

        let now = Date()
        let blendId = UUID().uuidString
        let localContribution = await buildLocalContribution(for: user.uid, now: now)

        let session = BlendSession(
            id: blendId,
            title: cleanedTitle,
            creatorUserId: user.uid,
            memberIds: [user.uid],
            contributions: localContribution.map { [$0] } ?? [],
            compatibility: nil,
            tracks: [],
            createdAt: now,
            refreshedAt: now
        )

        let sessionDict = try FirestoreCodableHelpers.encodeToDictionary(session)
        let blendRef = db.collection(Self.blendsCollection).document(blendId)
        try await blendRef.setData(sessionDict)
        await diagnostics.recordFirestoreWrite()

        if let contribution = localContribution {
            let memberDict = try FirestoreCodableHelpers.encodeToDictionary(contribution)
            try await blendRef
                .collection(Self.membersSubcollection)
                .document(user.uid)
                .setData(memberDict)
            await diagnostics.recordFirestoreWrite()
        }

        let uniqueInvitees = Array(Set(invitedUserIds)).filter { !$0.isEmpty && $0 != user.uid }
        if !uniqueInvitees.isEmpty {
            _ = try await inviteFriends(uniqueInvitees, toBlendId: blendId, blendTitle: cleanedTitle)
        }

        upsertLocalBlend(session)
        return session
    }

    /// Sends Blend invitations to one or more friends.
    @discardableResult
    public func inviteFriends(
        _ userIds: [String],
        toBlendId blendId: String,
        blendTitle: String? = nil
    ) async throws -> [SocialInvitation] {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let db = try bootstrap.firestore()
        let resolvedTitle = blendTitle ?? blends.first(where: { $0.id == blendId })?.title ?? "Blend"

        let uniqueInvitees = Array(Set(userIds)).filter { !$0.isEmpty && $0 != user.uid }
        guard !uniqueInvitees.isEmpty else { return [] }

        var created: [SocialInvitation] = []
        let batch = db.batch()
        let now = Date()
        let expiresAt = now.addingTimeInterval(7 * 86_400)

        for inviteeId in uniqueInvitees {
            let invitation = SocialInvitation(
                kind: .blend,
                targetId: blendId,
                targetTitle: resolvedTitle,
                inviterUserId: user.uid,
                inviteeUserId: inviteeId,
                token: UUID().uuidString,
                status: .pending,
                createdAt: now,
                expiresAt: expiresAt
            )
            let data = try FirestoreCodableHelpers.encodeToDictionary(invitation)
            let docRef = db.collection(Self.invitationsCollection).document(invitation.id)
            batch.setData(data, forDocument: docRef)
            created.append(invitation)
        }

        try await batch.commit()
        await diagnostics.recordFirestoreWrite(count: Int64(created.count))
        return created
    }

    /// Accepts a pending Blend invitation, joins the Blend, and syncs ONLY the current user's
    /// minimal `SocialTasteSummary` to `blends/{blendID}/members/{uid}`.
    public func acceptInvitation(_ invitation: SocialInvitation) async throws -> BlendSession {
        guard invitation.kind == .blend else {
            throw SocialError.invalidPayload("Invitation is not for a Blend.")
        }
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let db = try bootstrap.firestore()

        isBusy = true
        defer { isBusy = false }

        let inviteRef = db.collection(Self.invitationsCollection).document(invitation.id)
        try await inviteRef.updateData(["status": InvitationStatus.accepted.rawValue])
        await diagnostics.recordFirestoreWrite()

        let blendRef = db.collection(Self.blendsCollection).document(invitation.targetId)
        try await blendRef.updateData([
            "memberIds": FieldValue.arrayUnion([user.uid]),
            "refreshedAt": Timestamp(date: Date()),
        ])
        await diagnostics.recordFirestoreWrite()

        try await syncLocalTasteSummary(forBlendId: invitation.targetId)
        pendingInvitations.removeAll { $0.id == invitation.id }

        return try await refreshBlend(blendId: invitation.targetId)
    }

    /// Declines a pending Blend invitation.
    public func declineInvitation(_ invitation: SocialInvitation) async throws {
        _ = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let db = try bootstrap.firestore()
        try await db.collection(Self.invitationsCollection)
            .document(invitation.id)
            .updateData(["status": InvitationStatus.declined.rawValue])
        await diagnostics.recordFirestoreWrite()
        pendingInvitations.removeAll { $0.id == invitation.id }
    }

    /// Adds a participant UID directly to a Blend's member list.
    public func addParticipant(userId: String, toBlendId blendId: String) async throws {
        _ = try authService.requireAuthenticatedUser(allowAnonymous: false)
        guard !userId.isEmpty else {
            throw SocialError.invalidPayload("Participant userId cannot be empty.")
        }
        let db = try bootstrap.firestore()
        try await db.collection(Self.blendsCollection)
            .document(blendId)
            .updateData([
                "memberIds": FieldValue.arrayUnion([userId]),
                "refreshedAt": Timestamp(date: Date()),
            ])
        await diagnostics.recordFirestoreWrite()
    }

    /// Removes a participant from a Blend and deletes their taste contribution sub-document.
    public func removeParticipant(userId: String, fromBlendId blendId: String) async throws {
        let currentUser = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let db = try bootstrap.firestore()
        let blendRef = db.collection(Self.blendsCollection).document(blendId)

        let snapshot = try await blendRef.getDocument()
        await diagnostics.recordFirestoreRead()
        let existing = try FirestoreCodableHelpers.decode(BlendSession.self, from: snapshot)

        guard existing.creatorUserId == currentUser.uid || userId == currentUser.uid else {
            throw SocialError.permissionDenied("Only the Blend creator can remove other participants.")
        }

        try await blendRef.updateData([
            "memberIds": FieldValue.arrayRemove([userId]),
            "refreshedAt": Timestamp(date: Date()),
        ])
        try await blendRef.collection(Self.membersSubcollection).document(userId).delete()
        await diagnostics.recordFirestoreWrite(count: 2)

        if userId == currentUser.uid {
            blends.removeAll { $0.id == blendId }
        }
    }

    // MARK: - Privacy-Preserving Taste Sync

    /// Syncs ONLY the current user's minimal, privacy-preserving `SocialTasteSummary`
    /// to `blends/{blendID}/members/{uid}` — NEVER raw listening history.
    @discardableResult
    public func syncLocalTasteSummary(forBlendId blendId: String) async throws -> BlendMemberContribution {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let db = try bootstrap.firestore()

        guard let contribution = await buildLocalContribution(for: user.uid, now: Date()) else {
            throw SocialError.unconfigured(reason: "SocialRecommendationBridge is not configured.")
        }

        let dict = try FirestoreCodableHelpers.encodeToDictionary(contribution)
        try await db.collection(Self.blendsCollection)
            .document(blendId)
            .collection(Self.membersSubcollection)
            .document(user.uid)
            .setData(dict, merge: true)
        await diagnostics.recordFirestoreWrite()

        return contribution
    }

    // MARK: - Refresh & Generation

    /// Refreshes a Blend's compatibility breakdown and generates a fair, diverse,
    /// explanation-annotated playlist via `SocialRecommendationBridge` + `BlendCalculator`.
    public func refreshBlend(
        blendId: String,
        options: BlendCalculator.SelectionOptions = BlendCalculator.SelectionOptions()
    ) async throws -> BlendSession {
        _ = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let db = try bootstrap.firestore()
        guard let recommendationBridge else {
            throw SocialError.unconfigured(reason: "SocialRecommendationBridge is required to refresh a Blend.")
        }

        isBusy = true
        defer { isBusy = false }

        let blendRef = db.collection(Self.blendsCollection).document(blendId)
        let docSnapshot = try await blendRef.getDocument()
        await diagnostics.recordFirestoreRead()
        var session = try FirestoreCodableHelpers.decode(BlendSession.self, from: docSnapshot)

        let membersSnapshot = try await blendRef
            .collection(Self.membersSubcollection)
            .limit(to: SocialQueryLimits.maxPageSize)
            .getDocuments()
        await diagnostics.recordFirestoreRead(count: Int64(max(1, membersSnapshot.documents.count)))

        let contributions: [BlendMemberContribution] = membersSnapshot.documents.compactMap { doc in
            try? FirestoreCodableHelpers.decode(BlendMemberContribution.self, from: doc.data())
        }
        let tasteSummaries = contributions.map(\.tasteSummary)

        let breakdown = BlendCalculator.computeCompatibility(for: tasteSummaries)
        latestBreakdowns[blendId] = breakdown

        // Request an expanded candidate pool so BlendCalculator can enforce artist diversity & fairness.
        let candidateLimit = min(100, max(options.targetCount * 2, options.targetCount + 15))
        let rawCandidates = try await recommendationBridge.recommendTracks(
            for: tasteSummaries,
            excluding: [],
            discoveryIntensity: options.discoveryIntensity,
            familiarityBalance: options.familiarityBalance,
            limit: candidateLimit
        )

        let selectedTracks = BlendCalculator.selectTracks(
            candidates: rawCandidates,
            participants: tasteSummaries,
            options: options
        )

        session.contributions = contributions
        session.compatibility = breakdown.toReport()
        session.tracks = selectedTracks
        session.refreshedAt = Date()

        let encoded = try FirestoreCodableHelpers.encodeToDictionary(session)
        try await blendRef.setData(encoded, merge: true)
        await diagnostics.recordFirestoreWrite()

        upsertLocalBlend(session)
        return session
    }

    // MARK: - Library Export & Sharing

    /// Saves selected tracks from a Blend into the user's local library.
    public func saveTracksToLibrary(_ tracks: [SocialTrackRef]) async throws {
        guard let libraryBridge else {
            throw SocialError.unconfigured(reason: "SocialLibraryBridge is not configured.")
        }
        guard !tracks.isEmpty else { return }
        try await libraryBridge.addTracksToLibrary(tracks)
    }

    /// Exports a Blend playlist into a new local playlist via `SocialLibraryBridge`.
    @discardableResult
    public func exportBlendToLocalPlaylist(
        blendId: String,
        customTitle: String? = nil
    ) async throws -> String {
        guard let libraryBridge else {
            throw SocialError.unconfigured(reason: "SocialLibraryBridge is not configured.")
        }
        let session = try await fetchBlend(id: blendId)
        let title = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? customTitle!
            : session.title
        let description = session.compatibility?.summaryText ?? "Exported from OpenTune Blend"
        let trackRefs = session.tracks.map(\.track)
        return try await libraryBridge.createLocalPlaylist(
            title: title,
            description: description,
            tracks: trackRefs
        )
    }

    /// Generates a shareable universal link for a Blend session.
    public func shareBlendLink(
        blendId: String,
        baseURL: URL = QRCodeGenerator.defaultBaseURL
    ) -> URL {
        baseURL.appendingPathComponent("blend").appendingPathComponent(blendId)
    }

    /// Fetches a Blend document by ID.
    public func fetchBlend(id blendId: String) async throws -> BlendSession {
        if let cached = blends.first(where: { $0.id == blendId }) {
            return cached
        }
        let db = try bootstrap.firestore()
        let snapshot = try await db.collection(Self.blendsCollection).document(blendId).getDocument()
        await diagnostics.recordFirestoreRead()
        let session = try FirestoreCodableHelpers.decode(BlendSession.self, from: snapshot)
        upsertLocalBlend(session)
        return session
    }

    // MARK: - Live Observation

    /// Starts observing all Blends the current user belongs to and any pending Blend invitations.
    public func startObserving() async throws {
        let user = try authService.requireAuthenticatedUser(allowAnonymous: false)
        let db = try bootstrap.firestore()

        await listenerRegistry.removeScope(Self.blendsScope)
        await listenerRegistry.removeScope(Self.invitationsScope)

        let blendsQuery = db.collection(Self.blendsCollection)
            .whereField("memberIds", arrayContains: user.uid)
            .limit(to: SocialQueryLimits.defaultPageSize)

        let blendsReg = blendsQuery.addSnapshotListener { [weak self] snapshot, error in
            if let error {
                SocialLogger.firestore.error("Blend observation failed: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
                return
            }
            guard let documents = snapshot?.documents else { return }
            let decoded: [BlendSession] = documents.compactMap { doc in
                try? FirestoreCodableHelpers.decode(BlendSession.self, from: doc.data())
            }.sorted { $0.refreshedAt > $1.refreshedAt }

            Task { @MainActor [weak self] in
                self?.blends = decoded
            }
        }
        await listenerRegistry.registerFirestoreListener(scope: Self.blendsScope, registration: blendsReg)

        let invitesQuery = db.collection(Self.invitationsCollection)
            .whereField("inviteeUserId", isEqualTo: user.uid)
            .whereField("kind", isEqualTo: InvitationKind.blend.rawValue)
            .whereField("status", isEqualTo: InvitationStatus.pending.rawValue)
            .limit(to: SocialQueryLimits.defaultPageSize)

        let invitesReg = invitesQuery.addSnapshotListener { [weak self] snapshot, error in
            if let error {
                SocialLogger.firestore.error("Blend invitation observation failed: \(SocialLogger.redact(text: error.localizedDescription), privacy: .public)")
                return
            }
            guard let documents = snapshot?.documents else { return }
            let decoded: [SocialInvitation] = documents.compactMap { doc in
                try? FirestoreCodableHelpers.decode(SocialInvitation.self, from: doc.data())
            }.sorted { $0.createdAt > $1.createdAt }

            Task { @MainActor [weak self] in
                self?.pendingInvitations = decoded
            }
        }
        await listenerRegistry.registerFirestoreListener(scope: Self.invitationsScope, registration: invitesReg)
    }

    /// Stops observing Blends and Blend invitations.
    public func stopObserving() async {
        await listenerRegistry.removeScope(Self.blendsScope)
        await listenerRegistry.removeScope(Self.invitationsScope)
    }

    // MARK: - Private Helpers

    /// Builds a privacy-minimized `BlendMemberContribution` from `SocialRecommendationBridge.localTasteProfile()`.
    /// Strips `recentTrackRefs` and caps vector sizes so raw listening history is never uploaded.
    private func buildLocalContribution(for uid: String, now: Date) async -> BlendMemberContribution? {
        guard let recommendationBridge else { return nil }
        let rawProfile = await recommendationBridge.localTasteProfile()
        let minimalSummary = sanitizeTasteSummary(rawProfile, userId: uid, now: now)
        return BlendMemberContribution(
            userId: uid,
            tasteSummary: minimalSummary,
            contributedTrackIds: Array(minimalSummary.topTrackIds.prefix(25)),
            updatedAt: now
        )
    }

    /// Strips raw history and bounds map sizes to a privacy-preserving summary.
    public static func sanitizeTasteSummary(
        _ summary: SocialTasteSummary,
        userId: String,
        now: Date = Date()
    ) -> SocialTasteSummary {
        let topGenres = Dictionary(
            uniqueKeysWithValues: summary.topGenres
                .filter { $0.value > 0 && $0.value.isFinite }
                .sorted { $0.value > $1.value }
                .prefix(20)
                .map { ($0.key, $0.value) }
        )
        let topArtists = Dictionary(
            uniqueKeysWithValues: summary.topArtists
                .filter { $0.value > 0 && $0.value.isFinite }
                .sorted { $0.value > $1.value }
                .prefix(30)
                .map { ($0.key, $0.value) }
        )
        let moodWeights = Dictionary(
            uniqueKeysWithValues: summary.moodWeights
                .filter { $0.value > 0 && $0.value.isFinite }
                .sorted { $0.value > $1.value }
                .prefix(12)
                .map { ($0.key, $0.value) }
        )
        return SocialTasteSummary(
            userId: userId,
            topGenres: topGenres,
            topArtists: topArtists,
            moodWeights: moodWeights,
            topTrackIds: Array(summary.topTrackIds.prefix(25)),
            recentTrackRefs: [],
            averageEnergy: summary.averageEnergy.map { min(1.0, max(0.0, $0)) },
            averageTempoBPM: summary.averageTempoBPM.map { min(260.0, max(30.0, $0)) },
            updatedAt: now
        )
    }

    private func sanitizeTasteSummary(
        _ summary: SocialTasteSummary,
        userId: String,
        now: Date
    ) -> SocialTasteSummary {
        Self.sanitizeTasteSummary(summary, userId: userId, now: now)
    }

    private func upsertLocalBlend(_ session: BlendSession) {
        if let idx = blends.firstIndex(where: { $0.id == session.id }) {
            blends[idx] = session
        } else {
            blends.insert(session, at: 0)
        }
    }
}
