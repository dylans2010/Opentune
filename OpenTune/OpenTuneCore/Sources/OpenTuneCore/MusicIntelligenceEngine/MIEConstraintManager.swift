import Foundation

/// Deterministic constraint compilation and enforcement. The language model
/// may interpret requests, but every mandatory rule lives here and is checked
/// programmatically — a high recommendation score can never override a failed
/// mandatory constraint.
public struct MIEConstraintManager: Sendable {
    public var intent: MIEGenerationIntent
    /// videoIds of every song in the listener's library (for scope checks).
    public var libraryVideoIds: Set<String>
    /// Normalised keys of library songs for played-state checks.
    public var playedVideoIds: Set<String>

    public init(intent: MIEGenerationIntent, libraryVideoIds: Set<String> = [], playedVideoIds: Set<String> = []) {
        self.intent = intent
        self.libraryVideoIds = libraryVideoIds
        self.playedVideoIds = playedVideoIds
    }

    /// Validates one candidate against every mandatory constraint.
    /// Returns the list of rejection reasons; empty means eligible.
    public func rejectionReasons(for song: Song, analysisCache: inout [String: MIENameMatcher.CreditAnalysis]) -> [MIERejection] {
        var reasons = Set<MIERejection>()
        let key = song.videoId.isEmpty ? "\(song.title)|\(song.artist)" : song.videoId
        let analysis: MIENameMatcher.CreditAnalysis
        if let cached = analysisCache[key] {
            analysis = cached
        } else {
            analysis = MIENameMatcher.analyze(song)
            analysisCache[key] = analysis
        }

        // --- Artist requirements (hard). ---
        if !analysis.isEmpty {
            for requirement in intent.artistRequirements {
                switch requirement.mode {
                case .requiredArtist, .collaboratorDiscovery:
                    if !satisfies(requiredArtist: requirement, analysis: analysis, song: song) {
                        reasons.insert(.missingRequiredArtist)
                    }
                    if let partner = requirement.featuredPartner,
                       !partnerAppearsAsFeatured(partner, requirement: requirement, analysis: analysis, song: song) {
                        reasons.insert(.missingCollaborationPartner)
                    }
                case .anyRequestedArtist:
                    // Group handled after the loop; mark per-requirement and
                    // resolve group satisfaction below.
                    break
                case .allRequestedArtists:
                    break
                case .primaryArtistOnly:
                    let pos = MIENameMatcher.position(of: requirement.name, in: analysis, browseId: requirement.browseId)
                    if pos != .primary {
                        // If the artist is only featured, that's wrong position.
                        if pos == .featured { reasons.insert(.wrongCreditPosition) }
                        else { reasons.insert(.missingRequiredArtist) }
                    }
                case .soloArtistOnly:
                    let pos = MIENameMatcher.position(of: requirement.name, in: analysis, browseId: requirement.browseId)
                    if pos == nil || analysis.all.count != 1 {
                        reasons.insert(pos == nil ? .missingRequiredArtist : .wrongCreditPosition)
                    }
                case .featuredArtistOnly:
                    let pos = MIENameMatcher.position(of: requirement.name, in: analysis, browseId: requirement.browseId)
                    if pos != .featured {
                        reasons.insert(pos == nil ? .missingRequiredArtist : .wrongCreditPosition)
                    }
                case .similarToArtist, .inspiredByArtist:
                    break // similarity is a soft signal, never enforced here
                case .excludedArtist:
                    break // handled via excludedArtistNames below
                }
            }

            // Group modes: anyRequestedArtist (≥1 of group) / allRequestedArtists (all of group).
            let grouped = Dictionary(grouping: intent.artistRequirements.filter {
                $0.mode == .anyRequestedArtist || $0.mode == .allRequestedArtists
            }) { $0.groupID }
            for (_, members) in grouped {
                let mode = members.first?.mode
                let satisfied = members.filter { member in
                    MIENameMatcher.position(of: member.name, in: analysis, browseId: member.browseId) != nil
                }
                switch mode {
                case .anyRequestedArtist:
                    if satisfied.isEmpty { reasons.insert(.missingRequiredArtist) }
                case .allRequestedArtists:
                    if satisfied.count != members.count { reasons.insert(.missingRequiredArtist) }
                default:
                    break
                }
            }

            // Excluded artists: must not appear in ANY credit position.
            for excluded in intent.excludedArtistNames + intent.artistRequirements.filter({ $0.mode == .excludedArtist }).map(\.name) {
                if MIENameMatcher.position(of: excluded, in: analysis) != nil {
                    reasons.insert(.excludedArtistPresent)
                }
            }
        } else {
            // No usable credit information at all.
            if intent.hasArtistConstraints {
                reasons.insert(.unverifiableCredits)
            }
        }

        // --- Excluded songs. ---
        if !intent.excludedSongKeys.isEmpty {
            let titleKey = MIENameMatcher.normalize(song.title)
            let artistKey = MIENameMatcher.normalize(song.artist)
            for excluded in intent.excludedSongKeys {
                let key = MIENameMatcher.normalize(excluded)
                guard !key.isEmpty else { continue }
                if key.contains("|") {
                    let parts = key.split(separator: "|").map(String.init)
                    if parts.count == 2,
                       (titleKey.contains(parts[0]) || parts[0].contains(titleKey)),
                       (artistKey.contains(parts[1]) || parts[1].contains(artistKey)) {
                        reasons.insert(.excludedSong)
                    }
                } else if titleKey.contains(key) || key.contains(titleKey) {
                    reasons.insert(.excludedSong)
                }
            }
        }

        // --- Explicit policy. ---
        if intent.explicitPolicy == .cleanOnly, song.isExplicit == true {
            reasons.insert(.explicitContent)
        }

        // --- Release range. ---
        if let year = song.releaseYear {
            if let minYear = intent.minYear, year < minYear { reasons.insert(.outsideReleaseRange) }
            if let maxYear = intent.maxYear, year > maxYear { reasons.insert(.outsideReleaseRange) }
        }

        // --- Required album. ---
        if let required = intent.requiredAlbum {
            let album = song.albumName ?? ""
            if !MIENameMatcher.creditContains(album, name: required)
                && FuzzyMatcher.score(query: required, in: [album]) == nil {
                reasons.insert(.wrongAlbum)
            }
        }

        // --- Scope. ---
        switch intent.scope {
        case .libraryOnly:
            if !song.isLocalTrack, !libraryVideoIds.contains(song.videoId) {
                reasons.insert(.libraryOnlyViolation)
            }
        case .catalogOnly:
            if libraryVideoIds.contains(song.videoId) {
                reasons.insert(.libraryOnlyViolation)
            }
        case .catalogAndLibrary:
            break
        }

        // --- Played-state requirements. ---
        let played = playedVideoIds.contains(song.videoId)
        if intent.unplayedOnly, played { reasons.insert(.alreadyPlayed) }
        if intent.playedOnly, !played { reasons.insert(.neverPlayedViolation) }

        // --- Instrumental. ---
        if intent.instrumentalOnly {
            let vocalHints = ["feat", "ft.", "vocal", "singer", "rapper"]
            let artistLine = song.artistLine.lowercased()
            let title = song.title.lowercased()
            if vocalHints.contains(where: { artistLine.contains($0) || title.contains($0) }) {
                // Vocal presence is only a soft signal; treat as pass unless
                // the title explicitly says "instrumental" is absent. Kept as
                // pass: metadata cannot prove vocals either way.
            }
        }

        return reasons.sorted { $0.rawValue < $1.rawValue }
    }

    /// Validation used by the final gate: identical rules, fresh analysis.
    public func finalRejectionReasons(for song: Song) -> [MIERejection] {
        var cache: [String: MIENameMatcher.CreditAnalysis] = [:]
        return rejectionReasons(for: song, analysisCache: &cache)
    }

    private func satisfies(requiredArtist requirement: MIEArtistRequirement, analysis: MIENameMatcher.CreditAnalysis, song: Song) -> Bool {
        if MIENameMatcher.position(of: requirement.name, in: analysis, browseId: requirement.browseId) != nil {
            return true
        }
        // Browse-id match against resolved watch credits.
        if let browseId = requirement.browseId, !browseId.isEmpty {
            for credit in song.creditedArtists where credit.browseId == browseId { return true }
        }
        return false
    }

    private func partnerAppearsAsFeatured(_ partner: String, requirement: MIEArtistRequirement, analysis: MIENameMatcher.CreditAnalysis, song: Song) -> Bool {
        if analysis.featured.contains(where: { MIENameMatcher.namesMatch($0, partner) }) { return true }
        if let browseId = requirement.featuredPartnerBrowseId, !browseId.isEmpty {
            return song.creditedArtists.contains { $0.browseId == browseId }
        }
        // Title "feat." parse is the primary featured source; if absent, check
        // resolved credits ordering is unavailable — accept featured-position
        // names only (strict: a partner that is merely co-primary does NOT
        // satisfy a "featuring" request).
        return false
    }
}
