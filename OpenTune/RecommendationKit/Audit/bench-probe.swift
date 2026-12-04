// RecommendationKit performance probe. Not a production target — run it
// against the release build of the package:
//
//   cd OpenTune/RecommendationKit
//   swift build -c release
//   swiftc -O bench-probe.swift \
//     -I .build/arm64-apple-macosx/release/Modules \
//     -L .build/arm64-apple-macosx/release \
//     -lRecommendationKit -lRecommendationNative -lRecommendationRankingCXX \
//     -o /tmp/rkbench && /tmp/rkbench
//
// (Adjust the .build triple for the host. It prints one line per probe.)

import Foundation
import RecommendationKit

final class ProbeCatalog: RecommendationCatalog, @unchecked Sendable {
    private let items: [MusicItem]
    init(count: Int) {
        var out: [MusicItem] = []
        out.reserveCapacity(count)
        for index in 0..<count {
            out.append(MusicItem(
                id: "song-\(index)",
                title: "Track \(index)",
                artistID: "artist-\(index % max(1, count / 12))",
                artistName: "Artist \(index % max(1, count / 12))",
                genreName: ["rock", "pop", "jazz", "electronic", "hip-hop"][index % 5],
                durationSeconds: 150 + Double(index % 180),
                releaseYear: 1980 + (index % 44)
            ))
        }
        items = out
    }

    func item(id: String) async -> MusicItem? {
        items.first { $0.id == id }
    }
    func libraryItems(limit: Int) async -> [MusicItem] { Array(items.prefix(limit)) }
    func popularItems(limit: Int) async -> [MusicItem] { Array(items.suffix(limit)) }
    func relatedItems(to item: MusicItem, limit: Int) async -> [MusicItem] {
        Array(items.filter { $0.artistKey == item.artistKey }.prefix(limit))
    }
    func searchItems(matching query: String, limit: Int) async -> [MusicItem] {
        Array(items.prefix(limit))
    }
}

final class ProbeStorage: RecommendationStorageLocation, @unchecked Sendable {
    let persistentRoot: URL
    let cacheRoot: URL
    init() {
        let base = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("rkbench-\(UUID().uuidString)")
        persistentRoot = base
        cacheRoot = base
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }
    func cleanup() { try? FileManager.default.removeItem(at: persistentRoot) }
}

func milliseconds(_ body: @Sendable @escaping () async -> Void) async -> Double {
    let start = ContinuousClock.now
    await body()
    let elapsed = start.duration(to: .now)
    return Double(elapsed.components.seconds) * 1_000
        + Double(elapsed.components.attoseconds) / 1e15
}

let librarySize = 2_000
let historySize = 500
let catalog = ProbeCatalog(count: librarySize)
let storage = ProbeStorage()
defer { storage.cleanup() }
let system = MusicRecommendationsSystem.make(
    catalog: catalog, storage: storage, scopeIdentifier: "bench"
)
await system.start()

let items = await catalog.libraryItems(limit: historySize)
let session = UUID()
let ingestMs = await milliseconds {
    for (index, item) in items.enumerated() {
        await system.handle(ListeningEvent.completed(
            item: item, sessionID: session,
            at: Date().addingTimeInterval(Double(index) * 200)
        ))
    }
}
print("ingest \(historySize) events: \(String(format: "%.2f", ingestMs)) ms")

let firstRecommendMs = await milliseconds {
    let bundle = await system.recommend(consumer: .home, policy: RecommendationPolicy(objective: .forYou, limit: 20))
    print("  (first: \(bundle.results.count) results, empty=\(bundle.emptyReason == .none ? "no" : "yes"))")
}
print("first recommend (cold cache, \(librarySize) items): \(String(format: "%.2f", firstRecommendMs)) ms")

let warmRecommendMs = await milliseconds {
    let bundle = await system.recommend(consumer: .home, policy: RecommendationPolicy(objective: .forYou, limit: 20))
    print("  (warm: \(bundle.results.count) results)")
}
print("warm recommend (cache hit): \(String(format: "%.2f", warmRecommendMs)) ms")

let flushMs = await milliseconds {
    await system.flush()
}
print("flush (profile + replay window): \(String(format: "%.2f", flushMs)) ms")

let restoreMs = await milliseconds {
    let again = MusicRecommendationsSystem.make(
        catalog: catalog, storage: storage, scopeIdentifier: "bench"
    )
    await again.start()
}
print("restore snapshot in a fresh system: \(String(format: "%.2f", restoreMs)) ms")

// Deterministic embedding similarity, 10k pairs.
let embeddingMs = await milliseconds {
    let engine = MusicEmbeddingEngine()
    var vectors: [MusicEmbedding] = []
    vectors.reserveCapacity(1_000)
    for item in items.prefix(1_000) { vectors.append(engine.embed(item: item)) }
    var total = 0.0
    let count = vectors.count
    guard count > 0 else { return }
    for index in 0..<5_000 {
        total += MusicSimilarityEngine.similarity(vectors[index % count], vectors[(index * 7) % count])
    }
    if total == 42 { print("") }
}
print("1k embeddings + 5k cosine pairs: \(String(format: "%.2f", embeddingMs)) ms")
