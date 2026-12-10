import Foundation
import Testing
@testable import RecommendationKit

private func searchOriginItem(
    _ id: String,
    title: String,
    artist: String,
    genre: String,
    duration: Double = 210
) -> MusicItem {
    MusicItem(
        id: id,
        title: title,
        artistID: artist,
        artistName: artist,
        genreName: genre,
        durationSeconds: duration
    )
}

private actor SearchOriginCatalog: RecommendationCatalog {
    private var byID: [String: MusicItem]
    private var library: [MusicItem]
    private var related: [String: [MusicItem]]
    private var searches: [String: [MusicItem]]

    init(
        items: [MusicItem],
        library: [MusicItem],
        related: [String: [MusicItem]] = [:],
        searches: [String: [MusicItem]] = [:]
    ) {
        byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        self.library = library
        self.related = related
        self.searches = searches
    }

    func item(id: String) async -> MusicItem? { byID[id] }
    func libraryItems(limit: Int) async -> [MusicItem] { Array(library.prefix(limit)) }
    func popularItems(limit: Int) async -> [MusicItem] { Array(library.suffix(limit)) }
    func relatedItems(to item: MusicItem, limit: Int) async -> [MusicItem] {
        Array((related[item.id] ?? []).prefix(limit))
    }
    func searchItems(matching query: String, limit: Int) async -> [MusicItem] {
        Array((searches[query] ?? []).prefix(limit))
    }
}

private struct SearchOriginStorage: RecommendationStorageLocation {
    let root: URL
    var persistentRoot: URL { root }
    var cacheRoot: URL { root }

    init(tag: String) {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("rk-search-origin-\(tag)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func delete() { try? FileManager.default.removeItem(at: root) }
}

@Suite("Search-origin automatic queues")
struct SearchOriginRecommendationTests {
    @Test("Search-origin queues prefer anchor relevance over unrelated listening history")
    func strictAnchorRejectsUnrelatedHistory() async {
        let storage = SearchOriginStorage(tag: "strict")
        defer { storage.delete() }
        let anchor = searchOriginItem("anchor", title: "Anchor Song", artist: "Anchor Artist", genre: "rock")
        let related = searchOriginItem("related", title: "Related Song", artist: "Related Artist", genre: "rock")
        let unrelated = searchOriginItem("unrelated", title: "Unrelated Song", artist: "Unrelated Artist", genre: "jazz")
        let catalog = SearchOriginCatalog(
            items: [anchor, related, unrelated],
            library: [anchor, related, unrelated],
            related: [anchor.id: [related, unrelated]],
            searches: [
                "Anchor Artist songs": [related],
                "Anchor Artist similar artists": [related],
                "rock essentials": [related],
            ]
        )
        let system = MusicRecommendationsSystem(
            orchestrator: RecommendationOrchestrator(
                catalog: catalog,
                storage: storage,
                scopeIdentifier: "strict"
            )
        )
        await system.start()
        for index in 0..<8 {
            await system.handle(
                ListeningEvent.completed(
                    item: unrelated,
                    sessionID: UUID(),
                    at: Date(timeIntervalSince1970: 1_800_000_000 + Double(index) * 200)
                )
            )
        }
        let sessionID = UUID()
        let origin = PlaybackOriginMetadata.search(track: anchor, query: "anchor artist anchor song", sessionID: sessionID)
        let sessionAnchor = await system.establishSearchSession(anchor: anchor, origin: origin)
        let request = RecommendationRequest(
            consumer: .automaticQueue,
            policy: RecommendationPolicy(objective: .search, limit: 5, explorationRate: 0),
            context: RecommendationContextSnapshot(
                source: .search,
                seedItemID: anchor.id,
                sessionID: sessionID,
                playbackOrigin: origin,
                searchAnchor: sessionAnchor
            ),
            seedItem: anchor,
            excludedItemIDs: [anchor.id]
        )

        let bundle = await system.recommend(request)
        let ids = bundle.results.map(\.item.id)
        #expect(ids.contains(related.id))
        #expect(!ids.contains(unrelated.id))
        let diagnostics = await system.orchestrator.diagnosticsSnapshot()
        #expect(diagnostics.contextualRejections > 0)
        let profile = await system.orchestrator.learning.snapshot()
        #expect(profile.lastRecommended[related.id] != nil)
    }

    @Test("Strict repetition penalties are applied before truncating the automatic queue")
    func strictRepetitionPenaltyPrecedesLimit() async {
        let storage = SearchOriginStorage(tag: "repeat-order")
        defer { storage.delete() }
        let anchor = searchOriginItem("repeat-anchor", title: "Anchor", artist: "Anchor Artist", genre: "rock")
        let repeated = searchOriginItem("aaa-repeated", title: "Same", artist: "Other Artist", genre: "rock")
        let alternative = searchOriginItem("zzz-alternative", title: "Same", artist: "Other Artist", genre: "rock")
        let catalog = SearchOriginCatalog(
            items: [anchor, repeated, alternative],
            library: [anchor, repeated, alternative],
            related: [anchor.id: [repeated, alternative]],
            searches: [
                "Anchor Artist songs": [repeated, alternative],
                "Anchor Artist similar artists": [repeated, alternative],
                "rock essentials": [repeated, alternative],
            ]
        )
        let system = MusicRecommendationsSystem(
            orchestrator: RecommendationOrchestrator(
                catalog: catalog,
                storage: storage,
                scopeIdentifier: "repeat-order"
            )
        )
        await system.start()
        await system.orchestrator.learning.noteRecommended([repeated.id], at: Date())
        let sessionID = UUID()
        let origin = PlaybackOriginMetadata.search(track: anchor, query: "anchor", sessionID: sessionID)
        let sessionAnchor = await system.establishSearchSession(anchor: anchor, origin: origin)
        let bundle = await system.recommend(
            RecommendationRequest(
                consumer: .automaticQueue,
                policy: RecommendationPolicy(objective: .search, limit: 1, explorationRate: 0),
                context: RecommendationContextSnapshot(
                    source: .search,
                    seedItemID: anchor.id,
                    sessionID: sessionID,
                    playbackOrigin: origin,
                    searchAnchor: sessionAnchor
                ),
                seedItem: anchor,
                excludedItemIDs: [anchor.id]
            )
        )
        #expect(bundle.results.map(\.item.id) == [alternative.id])
    }

    @Test("Automatic track playback does not replace the original search anchor")
    func automaticTrackDoesNotReanchor() async {
        let storage = SearchOriginStorage(tag: "anchor")
        defer { storage.delete() }
        let anchor = searchOriginItem("root", title: "Root", artist: "Root Artist", genre: "alternative rock")
        let automatic = searchOriginItem("automatic", title: "Automatic", artist: "Automatic Artist", genre: "alternative rock")
        let relatedToRoot = searchOriginItem("root-related", title: "Root Related", artist: "Root Related Artist", genre: "alternative rock")
        let unrelatedToRoot = searchOriginItem("pop-history", title: "Pop History", artist: "Pop Artist", genre: "dance pop")
        let catalog = SearchOriginCatalog(
            items: [anchor, automatic, relatedToRoot, unrelatedToRoot],
            library: [anchor, automatic, relatedToRoot, unrelatedToRoot],
            related: [
                anchor.id: [relatedToRoot, unrelatedToRoot],
                automatic.id: [unrelatedToRoot],
            ],
            searches: [
                "Root Artist songs": [relatedToRoot],
                "Root Artist similar artists": [relatedToRoot],
                "alternative rock essentials": [relatedToRoot],
            ]
        )
        let system = MusicRecommendationsSystem(
            orchestrator: RecommendationOrchestrator(
                catalog: catalog,
                storage: storage,
                scopeIdentifier: "anchor"
            )
        )
        await system.start()
        let sessionID = UUID()
        let origin = PlaybackOriginMetadata.search(track: anchor, query: "root", sessionID: sessionID)
        let sessionAnchor = await system.establishSearchSession(anchor: anchor, origin: origin)
        let request = RecommendationRequest(
            consumer: .automaticQueue,
            policy: RecommendationPolicy(objective: .search, limit: 5),
            context: RecommendationContextSnapshot(
                source: .search,
                seedItemID: automatic.id,
                sessionID: sessionID,
                playbackOrigin: origin,
                searchAnchor: sessionAnchor
            ),
            seedItem: automatic,
            excludedItemIDs: [anchor.id, automatic.id]
        )

        let bundle = await system.recommend(request)
        let ids = bundle.results.map(\.item.id)
        #expect(ids.contains(relatedToRoot.id))
        #expect(!ids.contains(unrelatedToRoot.id))
    }

    @Test("Search-origin queues return no filler when every candidate is unrelated")
    func strictAnchorReturnsFewerRatherThanUnrelatedFiller() async {
        let storage = SearchOriginStorage(tag: "no-filler")
        defer { storage.delete() }
        let anchor = searchOriginItem("no-filler-anchor", title: "Dense Rap Song", artist: "Rap Artist", genre: "hip-hop")
        let unrelated = searchOriginItem("quiet-jazz", title: "Quiet Jazz", artist: "Jazz Artist", genre: "jazz")
        let catalog = SearchOriginCatalog(
            items: [anchor, unrelated],
            library: [anchor, unrelated],
            related: [anchor.id: [unrelated]],
            searches: [
                "Rap Artist songs": [unrelated],
                "Rap Artist similar artists": [unrelated],
                "hip-hop essentials": [unrelated],
            ]
        )
        let system = MusicRecommendationsSystem(
            orchestrator: RecommendationOrchestrator(
                catalog: catalog,
                storage: storage,
                scopeIdentifier: "no-filler"
            )
        )
        await system.start()
        let sessionID = UUID()
        let origin = PlaybackOriginMetadata.search(track: anchor, query: "dense rap song", sessionID: sessionID)
        let sessionAnchor = await system.establishSearchSession(anchor: anchor, origin: origin)
        let bundle = await system.recommend(
            RecommendationRequest(
                consumer: .automaticQueue,
                policy: RecommendationPolicy(objective: .search, limit: 5, explorationRate: 0),
                context: RecommendationContextSnapshot(
                    source: .search,
                    seedItemID: anchor.id,
                    sessionID: sessionID,
                    playbackOrigin: origin,
                    searchAnchor: sessionAnchor
                ),
                seedItem: anchor,
                excludedItemIDs: [anchor.id]
            )
        )

        #expect(bundle.results.isEmpty)
        let diagnostics = await system.orchestrator.diagnosticsSnapshot()
        #expect(diagnostics.contextualRejections > 0)
        #expect(!diagnostics.contextualRejectionReasons.isEmpty)
    }

    @Test("Search sessions restore without replacing their anchor")
    func searchSessionPersists() async {
        let storage = SearchOriginStorage(tag: "persist")
        defer { storage.delete() }
        let anchor = searchOriginItem("persist-anchor", title: "Persist", artist: "Persist Artist", genre: "rock")
        let engine = SearchSessionIntelligenceEngine(storage: storage, scopeIdentifier: "persist")
        let origin = PlaybackOriginMetadata.search(track: anchor, query: "persist", sessionID: UUID())
        let established = await engine.establish(anchor: anchor, origin: origin)

        let restored = SearchSessionIntelligenceEngine(storage: storage, scopeIdentifier: "persist")
        let current = await restored.currentAnchor()
        #expect(current?.item.id == anchor.id)
        #expect(current?.sessionID == established.sessionID)
        #expect(current?.generation == established.generation)
    }

    @Test("Search-session continuation never replaces the original anchor")
    func searchSessionContinuationNeverReplacesOriginalAnchor() async {
        let storage = SearchOriginStorage(tag: "idempotent")
        defer { storage.delete() }
        let anchor = searchOriginItem("idem-anchor", title: "Same", artist: "Same Artist", genre: "rock")
        let engine = SearchSessionIntelligenceEngine(storage: storage, scopeIdentifier: "idempotent")
        let sessionID = UUID()
        let origin = PlaybackOriginMetadata.search(track: anchor, query: "same", sessionID: sessionID)
        let first = await engine.establishIfNeeded(anchor: anchor, origin: origin)
        let reused = await engine.establishIfNeeded(anchor: anchor, origin: origin)
        #expect(reused.sessionID == first.sessionID)
        #expect(reused.generation == first.generation)

        let replacement = searchOriginItem("replacement-anchor", title: "Replacement", artist: "Same Artist", genre: "rock")
        let replaced = await engine.establishIfNeeded(anchor: replacement, origin: origin)
        #expect(replaced.item.id == first.item.id)
        #expect(replaced.origin.identifier == first.origin.identifier)
        #expect(replaced.generation == first.generation)
    }

    @Test("Song flow rejects abrupt transitions only when multiple real signals agree")
    func songFlowRejectsOnlyEvidenceBackedAbruptTransitions() {
        let anchor = searchOriginItem("flow-anchor", title: "Flow", artist: "Flow Artist", genre: "electronic")
        let candidate = searchOriginItem("flow-candidate", title: "Candidate", artist: "Other Artist", genre: "folk")
        let abrupt = RecommendationRelevanceGuard.assess(
            anchor: anchor,
            candidate: candidate,
            signals: AnchorRelevanceSignals(
                musicalFlow: 0.1,
                genreCompatibility: 1,
                artistRelationship: 0,
                moodEnergyCompatibility: 0.05,
                transitionCompatibility: 0.1,
                tempoRhythmCompatibility: 0.05
            ),
            sources: [.relatedToSeed]
        )
        #expect(abrupt.rejectionReasons.contains(.abruptTransition))
        #expect(!abrupt.passes)

        let unknownAudio = RecommendationRelevanceGuard.assess(
            anchor: anchor,
            candidate: candidate,
            signals: AnchorRelevanceSignals(genreCompatibility: 1, artistRelationship: 0),
            sources: [.relatedToSeed]
        )
        #expect(!unknownAudio.rejectionReasons.contains(.abruptTransition))
    }

    @Test("Session drift prevention rejects mismatched automatic continuation sessions")
    func sessionDriftPreventionRejectsMismatchedSession() {
        let anchor = searchOriginItem("drift-anchor", title: "Drift", artist: "Drift Artist", genre: "rock")
        let sessionID = UUID()
        let sessionAnchor = SearchSessionAnchor(
            item: anchor,
            origin: PlaybackOriginMetadata.search(track: anchor, query: "drift", sessionID: sessionID),
            sessionID: sessionID,
            generation: 1
        )
        let request = RecommendationRequest(
            consumer: .automaticQueue,
            policy: RecommendationPolicy(objective: .search),
            context: RecommendationContextSnapshot(
                source: .search,
                seedItemID: anchor.id,
                sessionID: UUID(),
                playbackOrigin: sessionAnchor.origin,
                searchAnchor: sessionAnchor
            ),
            seedItem: anchor,
            excludedItemIDs: []
        )
        let drift = SessionDriftPreventionEngine.assess(request)
        #expect(!drift.allowsAutomaticContinuation)
        #expect(drift.reasons.contains(.sessionMismatch))
    }

    @Test("Provider seed relationships remain evidence when sparse metadata is missing")
    func sparseProviderRelatedCandidateIsNotDiscardedAsInsufficientEvidence() {
        let anchor = searchOriginItem("sparse-anchor", title: "Sparse Anchor", artist: "Sparse Artist", genre: "")
        let candidate = searchOriginItem("sparse-related", title: "Sparse Related", artist: "Other Artist", genre: "")
        let assessment = RecommendationRelevanceGuard.assess(
            anchor: anchor,
            candidate: candidate,
            signals: AnchorRelevanceSignals(artistRelationship: 0.3),
            sources: [.relatedToSeed]
        )
        #expect(assessment.passes)
        #expect(!assessment.rejectionReasons.contains(.insufficientEvidence))
    }

    @Test("Siri-originated anchored playback keeps a compatible strict continuation session")
    func siriAnchoredPlaybackDoesNotTriggerDrift() async {
        let storage = SearchOriginStorage(tag: "siri")
        defer { storage.delete() }
        let anchor = searchOriginItem("siri-anchor", title: "Siri Song", artist: "Siri Artist", genre: "rock")
        let engine = SearchSessionIntelligenceEngine(storage: storage, scopeIdentifier: "siri")
        let sessionID = UUID()
        let origin = PlaybackOriginMetadata(
            kind: .siri,
            identifier: anchor.id,
            searchQuery: nil,
            artistID: anchor.artistID,
            albumID: anchor.albumID,
            sessionID: sessionID,
            recommendationPolicy: .search
        )
        let sessionAnchor = await engine.establish(anchor: anchor, origin: origin)
        #expect(sessionAnchor.origin.kind == .siri)
        let drift = SessionDriftPreventionEngine.assess(
            RecommendationRequest(
                consumer: .automaticQueue,
                policy: RecommendationPolicy(objective: .search),
                context: RecommendationContextSnapshot(
                    source: .search,
                    seedItemID: anchor.id,
                    sessionID: sessionID,
                    playbackOrigin: origin,
                    searchAnchor: sessionAnchor
                ),
                seedItem: anchor,
                excludedItemIDs: []
            )
        )
        #expect(drift.allowsAutomaticContinuation)
        #expect(!drift.reasons.contains(.originKindMismatch))
    }

    @Test("Contextual priorities normalize when audio evidence is unavailable")
    func contextualPrioritiesNormalize() {
        let score = ContextualPriorityEngine.score(
            signals: AnchorRelevanceSignals(
                musicalFlow: 0.5,
                genreCompatibility: 1,
                artistRelationship: 1
            )
        )
        #expect(score.score > 0.7)
        #expect(score.usedSignals == 3)
        #expect(score.evidenceCoverage > 0.6)
    }

    @Test("Strict search continuations fail closed without a verified anchor, session, or origin")
    func strictContinuationRequiresVerifiedAnchorSessionAndOrigin() {
        let anchor = searchOriginItem("verified-anchor", title: "Verified", artist: "Verified Artist", genre: "rock")
        let sessionID = UUID()
        let origin = PlaybackOriginMetadata.search(track: anchor, query: "verified", sessionID: sessionID)
        let sessionAnchor = SearchSessionAnchor(item: anchor, origin: origin, sessionID: sessionID, generation: 1)
        let policy = RecommendationPolicy(objective: .search)

        let valid = SessionDriftPreventionEngine.assess(
            RecommendationRequest(
                consumer: .automaticQueue,
                policy: policy,
                context: RecommendationContextSnapshot(
                    source: .search,
                    seedItemID: anchor.id,
                    sessionID: sessionID,
                    playbackOrigin: origin,
                    searchAnchor: sessionAnchor
                ),
                seedItem: anchor,
                excludedItemIDs: []
            )
        )
        #expect(valid.allowsAutomaticContinuation)

        let missingAnchor = SessionDriftPreventionEngine.assess(
            RecommendationRequest(
                consumer: .automaticQueue,
                policy: policy,
                context: RecommendationContextSnapshot(
                    source: .search,
                    seedItemID: anchor.id,
                    sessionID: sessionID,
                    playbackOrigin: origin
                ),
                seedItem: anchor,
                excludedItemIDs: []
            )
        )
        #expect(!missingAnchor.allowsAutomaticContinuation)
        #expect(missingAnchor.reasons.contains(.missingAnchor))

        let missingSession = SessionDriftPreventionEngine.assess(
            RecommendationRequest(
                consumer: .automaticQueue,
                policy: policy,
                context: RecommendationContextSnapshot(
                    source: .search,
                    seedItemID: anchor.id,
                    playbackOrigin: origin,
                    searchAnchor: sessionAnchor
                ),
                seedItem: anchor,
                excludedItemIDs: []
            )
        )
        #expect(!missingSession.allowsAutomaticContinuation)
        #expect(missingSession.reasons.contains(.missingSession))

        let missingOrigin = SessionDriftPreventionEngine.assess(
            RecommendationRequest(
                consumer: .automaticQueue,
                policy: policy,
                context: RecommendationContextSnapshot(
                    source: .search,
                    seedItemID: anchor.id,
                    sessionID: sessionID,
                    searchAnchor: sessionAnchor
                ),
                seedItem: anchor,
                excludedItemIDs: []
            )
        )
        #expect(!missingOrigin.allowsAutomaticContinuation)
        #expect(missingOrigin.reasons.contains(.missingOrigin))
    }

    @Test("Search session fallback storage preserves the orchestrator personalization scope")
    func searchSessionFallbackUsesOrchestratorScope() async {
        let storage = SearchOriginStorage(tag: "scoped-fallback")
        defer { storage.delete() }
        let anchor = searchOriginItem("scoped-anchor", title: "Scoped", artist: "Scoped Artist", genre: "rock")
        let system = MusicRecommendationsSystem(
            orchestrator: RecommendationOrchestrator(
                catalog: SearchOriginCatalog(items: [anchor], library: [anchor]),
                storage: storage,
                scopeIdentifier: "Person A"
            )
        )
        let sessionID = UUID()
        _ = await system.establishSearchSession(
            anchor: anchor,
            origin: PlaybackOriginMetadata.search(track: anchor, query: "scoped", sessionID: sessionID)
        )

        let scopedFile = storage.persistentRoot
            .appendingPathComponent("RecommendationKit/sessions/person-a/search-session-anchor.json")
        let defaultFile = storage.persistentRoot
            .appendingPathComponent("RecommendationKit/sessions/default/search-session-anchor.json")
        #expect(FileManager.default.fileExists(atPath: scopedFile.path))
        #expect(!FileManager.default.fileExists(atPath: defaultFile.path))
    }

    @Test("Search-origin explanations do not claim an unplayed selected song is played often")
    func unplayedSearchSeedUsesTruthfulExplanation() {
        let seed = searchOriginItem("explain-seed", title: "New Search Song", artist: "Artist", genre: "rock")
        let candidate = searchOriginItem("explain-candidate", title: "Candidate", artist: "Artist", genre: "rock")
        var weights = [Double](repeating: 0, count: RecommendationFeatureVector.count)
        weights[ScoringFeature.similarity.rawValue] = 1
        let model = PersonalizationModel(
            objective: .search,
            weights: weights,
            trainedExamples: MusicModelTrainingSystem.minimumTrainingExamples
        )
        let vector = RecommendationFeatureVector([(ScoringFeature.similarity, 1)])
        let explanation = RecommendationExplanationEngine().explain(
            candidate: candidate,
            features: vector,
            model: model,
            context: RecommendationExplanationEngine.Context(
                seed: seed,
                profile: UserMusicProfile(),
                allowUnplayedSeed: true
            )
        )
        #expect(explanation?.reason == .similarToSelection(seed.title))
        #expect(explanation?.text == "Similar to \(seed.title)")
    }

    @Test("Absent listening history is not treated as a measured zero preference")
    func absentHistoryIsNotAZeroSignal() {
        let candidate = searchOriginItem("history-candidate", title: "Candidate", artist: "Artist", genre: "rock")
        #expect(RecommendationRelevanceGuard.historicalPreference(
            candidate: candidate,
            profile: UserMusicProfile(),
            now: Date()
        ) == nil)
    }
}
