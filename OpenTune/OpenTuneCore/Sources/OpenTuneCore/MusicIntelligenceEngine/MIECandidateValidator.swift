import Foundation

/// Candidate validation: deduplication, metadata enrichment (resolving artist
/// credits where possible), mandatory-constraint enforcement and rejection
/// accounting. Runs before ranking and again — via the quality gate — before
/// results are returned.
public struct MIECandidateValidator: Sendable {
    public var constraints: MIEConstraintManager
    public var environment: MIEEnvironment

    public init(constraints: MIEConstraintManager, environment: MIEEnvironment) {
        self.constraints = constraints
        self.environment = environment
    }

    public struct ValidationOutcome: Sendable {
        public var eligible: [MIECandidate]
        public var rejected: [MIECandidate]
        public var rejectionCounts: [MIERejection: Int]
        public var duplicatesRemoved: Int
        /// Songs whose credits were resolved from the provider during validation.
        public var enrichedCount: Int
    }

    /// Validates a raw song pool. Synchronous and deterministic — credit
    /// resolution that requires the network is requested via the shared
    /// resolver queue but validation itself uses whatever verified credit data
    /// is already available (resolved watch credits, artist field, title
    /// "feat." parse). Candidates with no credit information at all are
    /// rejected when artist constraints exist.
    public func validate(_ songs: [Song], existingIds: Set<String> = []) async -> ValidationOutcome {
        var seen = Set<String>(existingIds)
        var duplicatesRemoved = 0
        var eligible: [MIECandidate] = []
        var rejected: [MIECandidate] = []
        var rejectionCounts: [MIERejection: Int] = [:]
        var analysisCache: [String: MIENameMatcher.CreditAnalysis] = [:]
        var enriched = 0

        // Request credit enrichment for candidates that lack resolved credits
        // and carry hard artist constraints — bounded by the resolver's own
        // queue limits. Validation below does not wait for it; it uses the
        // structured credits already present.
        if constraints.intent.hasArtistConstraints {
            let needsEnrichment = songs.filter {
                !constraints.libraryVideoIds.contains($0.videoId)
                    && !SongArtistCredits.shared.isResolved($0.videoId)
                    && SongArtistCreditsResolver.isResolvable($0)
            }
            if !needsEnrichment.isEmpty {
                await SongArtistCreditsResolver.shared.enqueue(Array(needsEnrichment.prefix(120)), prioritized: true)
                enriched = min(120, needsEnrichment.count)
            }
        }

        for song in songs {
            let dedupeKey = song.videoId.isEmpty ? "\(song.title)|\(song.artist)" : song.videoId
            guard seen.insert(dedupeKey).inserted else {
                duplicatesRemoved += 1
                continue
            }
            var candidate = MIECandidate(song: song)
            candidate.metadataConfidence = metadataConfidence(of: song)
            let reasons = constraints.rejectionReasons(for: song, analysisCache: &analysisCache)
            candidate.rejectionReasons = reasons
            if reasons.isEmpty {
                eligible.append(candidate)
            } else {
                rejected.append(candidate)
                for reason in reasons { rejectionCounts[reason, default: 0] += 1 }
            }
        }

        return ValidationOutcome(
            eligible: eligible,
            rejected: rejected,
            rejectionCounts: rejectionCounts,
            duplicatesRemoved: duplicatesRemoved,
            enrichedCount: enriched
        )
    }

    /// The final independent validation gate run on the finished, ordered
    /// playlist. Any track that fails mandatory constraints is dropped here
    /// even if an upstream stage failed — this is the last line of defence
    /// for the 100% artist/exclusion compliance target.
    public func finalGate(_ songs: [Song]) -> (kept: [Song], dropped: [Song], violations: Int) {
        var kept: [Song] = []
        var dropped: [Song] = []
        var violations = 0
        for song in songs {
            let reasons = constraints.finalRejectionReasons(for: song)
            if reasons.isEmpty {
                kept.append(song)
            } else {
                dropped.append(song)
                violations += reasons.count
            }
        }
        return (kept, dropped, violations)
    }

    private func metadataConfidence(of song: Song) -> Double {
        var score = 0.0
        var total = 0.0
        func add(_ present: Bool, weight: Double = 1) {
            total += weight
            if present { score += weight }
        }
        add(!song.artist.isEmpty, weight: 2)
        add(song.albumName != nil)
        add(song.releaseYear != nil)
        add(song.genre != nil)
        add(song.durationMs > 0)
        add(!song.creditedArtists.isEmpty)
        add(SongArtistCredits.shared.isResolved(song.videoId))
        guard total > 0 else { return 0.3 }
        return score / total
    }
}
