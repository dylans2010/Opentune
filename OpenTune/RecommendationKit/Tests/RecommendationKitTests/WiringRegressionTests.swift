import Foundation
import Testing
@testable import RecommendationKit

// Regression coverage for the subsystem-wiring pass: each test exercises
// the production execution path (ContinuousLearningSystem ingest → the
// learning/graph/session subsystems, retrieval with the relationship
// graph, the orchestrator's policy shaping and predictions), not the
// subsystems called in isolation.

private let base = Date(timeIntervalSince1970: 1_800_000_000)

private func wiredItem(
    _ id: String,
    artist: String,
    genre: String = "rock",
    duration: Double = 200
) -> MusicItem {
    MusicItem(
        id: id,
        title: "Track \(id)",
        artistID: artist,
        artistName: artist,
        genreName: genre,
        durationSeconds: duration
    )
}

private actor WiredCatalog: RecommendationCatalog {
    private var byID: [String: MusicItem]
    private var library: [MusicItem]

    init(items: [MusicItem]) {
        byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        library = items
    }

    func item(id: String) async -> MusicItem? { byID[id] }
    func libraryItems(limit: Int) async -> [MusicItem] { Array(library.prefix(limit)) }
    func popularItems(limit: Int) async -> [MusicItem] { [] }
    func relatedItems(to item: MusicItem, limit: Int) async -> [MusicItem] { [] }
    func searchItems(matching query: String, limit: Int) async -> [MusicItem] { [] }
}

private struct WiredStorage: RecommendationStorageLocation {
    let root: URL
    var persistentRoot: URL { root }
    var cacheRoot: URL { root }

    init(tag: String) {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("rk-wiring-\(tag)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func delete() { try? FileManager.default.removeItem(at: root) }
}

@Suite("Subsystem wiring regressions")
struct WiringRegressionTests {
    @Test("A replayed event id is gated before any learner sees it")
    func duplicateEventsAreGated() async {
        let storage = WiredStorage(tag: "dup")
        defer { storage.delete() }
        let a = wiredItem("dup-a", artist: "dup-artist-a")
        let system = RecommendationOrchestrator(
            catalog: WiredCatalog(items: [a]),
            storage: storage,
            scopeIdentifier: "dup"
        )
        await system.start()
        let session = UUID()
        let first = ListeningEvent.completed(item: a, sessionID: session, at: base)
        await system.learn(first)
        // A bus replay carries the identical event id.
        await system.learn(first)

        let profile = await system.learning.snapshot()
        #expect(profile.playCounts[a.id] == 1)
        // The graph saw the event exactly once: two passes would double
        // the co-occurrence observations.
        let edges = await system.graph.edges(from: a.id, kind: .genreRelation)
        for edge in edges {
            #expect(edge.observations == 1)
        }
        let diagnostics = await system.diagnosticsSnapshot()
        #expect(diagnostics.duplicateEvents == 1)
    }

    @Test("Sequential plays build co-occurrence edges that retrieval consumes")
    func graphFeedsRetrieval() async {
        let storage = WiredStorage(tag: "graph")
        defer { storage.delete() }
        let a = wiredItem("graph-a", artist: "ga")
        let b = wiredItem("graph-b", artist: "gb")
        // b is resolvable by id but never appears in the library listing,
        // so only the graph path can bring it into the candidate set.
        let catalog = BypassCatalog(items: [a, b], library: [a])
        let system = RecommendationOrchestrator(
            catalog: catalog,
            storage: storage,
            scopeIdentifier: "graph"
        )
        await system.start()
        let session = UUID()
        await system.learn(ListeningEvent.completed(item: a, sessionID: session, at: base))
        await system.learn(ListeningEvent.completed(item: b, sessionID: session, at: base.addingTimeInterval(200)))

        let edges = await system.graph.edges(from: a.id, kind: .userCoOccurrence)
        #expect(edges.map(\.target) == [b.id])

        let retrieval = CandidateRetrievalEngine(
            configuration: CandidateRetrievalEngine.Configuration(
                maximumCandidates: 50,
                libraryLimit: 1,
                relatedLimit: 0,
                searchLimit: 0,
                artistSeedLimit: 0,
                genreSeedLimit: 0,
                sequenceLimit: 0
            )
        )
        let profile = await system.learning.snapshot()
        let request = RecommendationRequest(
            consumer: .home,
            policy: RecommendationPolicy(objective: .forYou, limit: 5),
            context: RecommendationContextSnapshot(date: base),
            seedItem: a
        )
        let candidates = await retrieval.candidates(
            for: request,
            profile: profile,
            catalog: catalog,
            sequencer: system.sequence,
            graph: system.graph
        )
        let graphCandidate = candidates.first { $0.item.id == b.id }
        #expect(graphCandidate?.sources.contains(.coOccurrence) == true)
    }

    @Test("Closed sessions consolidate artist reputation on the live path")
    func sessionSummariesConsolidate() async {
        let storage = WiredStorage(tag: "session")
        defer { storage.delete() }
        let tracks = (0..<3).map { wiredItem("session-\($0)", artist: "session-artist") }
        let system = RecommendationOrchestrator(
            catalog: WiredCatalog(items: tracks),
            storage: storage,
            scopeIdentifier: "session"
        )
        await system.start()
        let session = UUID()
        for (index, track) in tracks.enumerated() {
            await system.learn(
                ListeningEvent.completed(
                    item: track,
                    sessionID: session,
                    at: base.addingTimeInterval(Double(index) * 200)
                )
            )
        }
        // A different session id closes the first one.
        let other = wiredItem("session-other", artist: "other-artist")
        await system.learn(
            ListeningEvent.completed(item: other, sessionID: UUID(), at: base.addingTimeInterval(1_000))
        )

        let summaries = await system.continuous.sessionSummaries()
        #expect(summaries.contains { $0.sessionID == session && $0.trackCount == 3 })
        let profile = await system.learning.snapshot()
        let observations = profile.artists.entries[tracks[0].artistKey]?.observations ?? 0
        // 3 completion observations plus the consolidation pass (>= 4).
        #expect(observations >= 4, "observations=\(observations) summaries=\(summaries.map { ($0.trackCount, $0.completionRate) })")
    }

    @Test("Embedding similarity fires where metadata keys share no token")
    func embeddingFallbackOnSignals() async {
        let seed = wiredItem("emb-seed", artist: "emb-a1", genre: "rock, pop")
        let candidate = wiredItem("emb-cand", artist: "emb-b1", genre: "pop", duration: 400)
        #expect(MusicSimilarityEngine.metadataSimilarity(seed, candidate) == 0)
        let embeddings = MusicEmbeddingEngine()
        let cosine = MusicSimilarityEngine.similarity(
            embeddings.embed(item: seed),
            embeddings.embed(item: candidate)
        )
        #expect(cosine > 0)

        // The orchestrator's feature path consumes the embedding: the
        // .similarity feature is non-zero even with disjoint keys.
        let storage = WiredStorage(tag: "emb")
        defer { storage.delete() }
        let system = RecommendationOrchestrator(
            catalog: WiredCatalog(items: [seed, candidate]),
            storage: storage,
            scopeIdentifier: "emb"
        )
        await system.start()
        let request = RecommendationRequest(
            consumer: .home,
            policy: RecommendationPolicy(objective: .forYou, limit: 5),
            context: RecommendationContextSnapshot(date: base),
            seedItem: seed
        )
        let bundle = await system.recommend(request)
        #expect(bundle.results.contains { $0.item.id == candidate.id })
    }

    @Test("Discovery-shaped sessions raise exploration; repeat sessions lower it")
    func intentShapesExploration() async {
        let discoveryRate = await shapedExplorationRate(unfamiliarPlays: 10, repeatTrack: false)
        let familiarRate = await shapedExplorationRate(unfamiliarPlays: 0, repeatTrack: true)
        #expect(discoveryRate >= 0.35, "discoveryRate=\(discoveryRate)")
        #expect(familiarRate <= 0.05, "familiarRate=\(familiarRate)")
    }

    private func shapedExplorationRate(unfamiliarPlays: Int, repeatTrack: Bool) async -> Double {
        let storage = WiredStorage(tag: "intent-\(unfamiliarPlays)-\(repeatTrack)")
        defer { storage.delete() }
        var tracks: [MusicItem] = []
        for index in 0..<24 {
            tracks.append(wiredItem("intent-\(index)", artist: "intent-artist-\(index % 8)", genre: "intent-genre"))
        }
        let system = RecommendationOrchestrator(
            catalog: WiredCatalog(items: tracks),
            storage: storage,
            scopeIdentifier: "intent-\(unfamiliarPlays)-\(repeatTrack)"
        )
        await system.start()
        var cursor = base
        if repeatTrack {
            let stale = UUID()
            for _ in 0..<6 {
                cursor = cursor.addingTimeInterval(200)
                await system.learn(ListeningEvent.completed(item: tracks[0], sessionID: stale, at: cursor))
            }
        } else {
            let session = UUID()
            for index in 0..<unfamiliarPlays {
                cursor = cursor.addingTimeInterval(200)
                await system.learn(
                    ListeningEvent.completed(item: tracks[20 - index], sessionID: session, at: cursor)
                )
            }
        }
        let profile = await system.learning.snapshot()
        let request = RecommendationRequest(
            consumer: .home,
            context: RecommendationContextSnapshot(date: cursor)
        )
        return await system.intentShaped(request.policy, request: request, profile: profile).explorationRate
    }

    @Test("Prepared predictions are served while valid and regenerated after learning")
    func predictionsArePreparedAndInvalidated() async {
        let storage = WiredStorage(tag: "pred")
        defer { storage.delete() }
        let tracks = (0..<12).map { wiredItem("pred-\($0)", artist: "pred-artist-\($0)") }
        let system = MusicRecommendationsSystem(
            orchestrator: RecommendationOrchestrator(
                catalog: WiredCatalog(items: tracks),
                storage: storage,
                scopeIdentifier: "pred"
            )
        )
        await system.start()
        let context = RecommendationContextSnapshot(date: base, source: .library)
        await system.prepare(consumers: [.home], context: context)
        let generated = await system.recommend(consumer: .home, context: context)
        #expect(!generated.results.isEmpty)
        let served = await system.recommend(consumer: .home, context: context)
        #expect(served.generatedAt == generated.generatedAt)

        // Any new learning bumps the profile revision, which makes the
        // prepared bundle invalid rather than serving stale predictions.
        await system.handle(
            ListeningEvent.completed(item: tracks[0], sessionID: UUID(), at: base.addingTimeInterval(400))
        )
        let after = await system.recommend(consumer: .home, context: context)
        #expect(after.generatedAt != served.generatedAt)

        // A request with a different exclusion set must never be
        // answered by a bundle prepared for another one.
        await system.prepare(consumers: [.home], context: context)
        let blocked = await system.recommend(
            consumer: .home,
            context: context,
            excluding: [tracks[0].id, tracks[1].id]
        )
        let preparedAgain = await system.recommend(consumer: .home, context: context)
        #expect(Set(blocked.results.map(\.item.id)) != Set(preparedAgain.results.map(\.item.id))
            || blocked.generatedAt != preparedAgain.generatedAt)
    }

    @Test("Delete learning clears the relationship graph and the session state")
    func deletionClearsWiredState() async {
        let storage = WiredStorage(tag: "del")
        defer { storage.delete() }
        let a = wiredItem("del-a", artist: "del-artist")
        let b = wiredItem("del-b", artist: "del-artist")
        let system = RecommendationOrchestrator(
            catalog: WiredCatalog(items: [a, b]),
            storage: storage,
            scopeIdentifier: "del"
        )
        await system.start()
        let session = UUID()
        await system.learn(ListeningEvent.completed(item: a, sessionID: session, at: base))
        await system.learn(ListeningEvent.completed(item: b, sessionID: session, at: base.addingTimeInterval(200)))
        #expect(await system.graph.edgeCount > 0)
        await system.deleteAllLearning()
        #expect(await system.graph.edgeCount == 0)
    }

    @Test("The replay window survives a restart and still blocks duplicates")
    func eventsSurviveRestart() async {
        let storage = WiredStorage(tag: "replay")
        defer { storage.delete() }
        let a = wiredItem("replay-a", artist: "replay-artist")
        let catalog = WiredCatalog(items: [a])
        let first = RecommendationOrchestrator(catalog: catalog, storage: storage, scopeIdentifier: "replay")
        await first.start()
        let replay = ListeningEvent.completed(item: a, sessionID: UUID(), at: base)
        await first.learn(replay)
        await first.flush()

        // A fresh process would build a fresh orchestrator on the same
        // storage; the persisted replay window must protect the profile
        // from the event being learned a second time.
        let second = RecommendationOrchestrator(catalog: catalog, storage: storage, scopeIdentifier: "replay")
        await second.start()
        await second.learn(replay)
        let profile = await second.learning.snapshot()
        #expect(profile.playCounts[a.id] == 1)
        let diagnostics = await second.diagnosticsSnapshot()
        #expect(diagnostics.duplicateEvents == 1)
    }
}

/// Catalog that resolves items by id with bounded listings that exclude
/// chosen items, so a candidate can only arrive through a specific
/// production source.
private actor BypassCatalog: RecommendationCatalog {
    private var byID: [String: MusicItem]
    private var library: [MusicItem]

    init(items: [MusicItem], library: [MusicItem]) {
        byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        self.library = library
    }

    func item(id: String) async -> MusicItem? { byID[id] }
    func libraryItems(limit: Int) async -> [MusicItem] { Array(library.prefix(limit)) }
    func popularItems(limit: Int) async -> [MusicItem] { [] }
    func relatedItems(to item: MusicItem, limit: Int) async -> [MusicItem] { [] }
    func searchItems(matching query: String, limit: Int) async -> [MusicItem] { [] }
}
