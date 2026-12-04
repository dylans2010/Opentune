import Foundation
import Testing
@testable import RecommendationKit

private struct TemporaryStorage: RecommendationStorageLocation {
    let persistentRoot: URL
    var cacheRoot: URL { persistentRoot.appendingPathComponent("Caches", isDirectory: true) }
}

private func makeStorage() -> TemporaryStorage {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("RecommendationKitTests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return TemporaryStorage(persistentRoot: root)
}

private func makeResult(_ id: String, objective: RecommendationObjective) -> RecommendationResult {
    RecommendationResult(
        item: MusicItem(id: id, title: id),
        score: 1,
        confidence: 0.5,
        recommendationID: "rec-\(id)",
        modelVersion: 1
    )
}

@Test("Trained models are persisted even when no snapshot file exists")
func freshSnapshotForModels() async {
    let persistence = RecommendationPersistenceSystem(storage: makeStorage())
    #expect(await persistence.load() == nil)
    #expect(await persistence.save(models: [], safeUserScope: "local") == true)
    let reloaded = await persistence.load(scope: "local")
    #expect(reloaded != nil)
    #expect(reloaded?.safeUserScope == "local")
}

@Test("Every scope is written to its own file and never leaks into another")
func scopesAreIsolated() async {
    let storage = makeStorage()
    let persistence = RecommendationPersistenceSystem(storage: storage)
    var profileA = UserMusicProfile()
    profileA.revision = 7
    #expect(await persistence.save(profile: profileA, models: [], safeUserScope: "alpha"))
    #expect(await persistence.load(scope: "beta") == nil)
    let loadedA = await persistence.load(scope: "alpha")
    #expect(loadedA?.profile.revision == 7)
    #expect(await persistence.load(scope: "alpha")?.safeUserScope == "alpha")

    let root = storage.persistentRoot
        .appendingPathComponent("RecommendationKit", isDirectory: true)
        .appendingPathComponent("profiles", isDirectory: true)
    let alphaFile = root.appendingPathComponent("alpha/learning.json")
    #expect(FileManager.default.fileExists(atPath: alphaFile.path))
}

@Test("A checksum mismatch quarantines the file instead of loading it")
func checksumMismatchIsQuarantined() async {
    let storage = makeStorage()
    let persistence = RecommendationPersistenceSystem(storage: storage)
    #expect(await persistence.save(profile: UserMusicProfile(), models: [], safeUserScope: "local"))
    let url = await persistence.fileURL(for: "local")

    var snapshot = RecommendationLearningSnapshot(
        safeUserScope: "local",
        profile: UserMusicProfile(),
        models: []
    )
    snapshot.checksum = 42
    let data = try! JSONEncoder().encode(snapshot)
    try! data.write(to: url, options: .atomic)

    #expect(await persistence.load(scope: "local") == nil)
    let aside = url.deletingLastPathComponent().appendingPathComponent("learning.unreadable.json")
    #expect(FileManager.default.fileExists(atPath: aside.path))
}

@Test("Imported state is rejected when it belongs to another scope")
func restoreValidatesScope() async {
    let storage = makeStorage()
    let persistence = RecommendationPersistenceSystem(storage: storage)
    #expect(await persistence.save(profile: UserMusicProfile(), models: [], safeUserScope: "alpha"))
    let data = await persistence.export()
    #expect(data != nil)
    #expect(await persistence.restore(data!, scope: "beta") == false)
    #expect(await persistence.restore(data!, scope: "gamma") == false)
    #expect(await persistence.restore(Data("not json".utf8)) == false)
    #expect(await persistence.restore(data!, scope: "alpha") == true)
}

@Test("The result cache distinguishes limit, exclusions and policy")
func cacheKeyCoversTheRequest() async {
    let cache = RecommendationCacheSystem(capacity: 8)
    let profile = UserMusicProfile()
    let bundle = RecommendationResultBundle(
        results: [makeResult("a", objective: .quickPicks)],
        objective: .quickPicks,
        modelVersion: 1,
        emptyReason: .none
    )

    var first = RecommendationRequest(consumer: .quickPicks)
    first.policy.limit = 5
    await cache.store(bundle, for: first, profile: profile, modelVersion: 1, catalogGeneration: 0)
    #expect(await cache.cached(for: first, profile: profile, modelVersion: 1, catalogGeneration: 0) != nil)

    var second = RecommendationRequest(consumer: .quickPicks)
    second.policy.limit = 25
    #expect(await cache.cached(for: second, profile: profile, modelVersion: 1, catalogGeneration: 0) == nil)

    var excluded = RecommendationRequest(consumer: .quickPicks, excludedItemIDs: ["a"])
    excluded.policy.limit = 5
    #expect(await cache.cached(for: excluded, profile: profile, modelVersion: 1, catalogGeneration: 0) == nil)

    var varied = RecommendationRequest(consumer: .quickPicks)
    varied.policy.limit = 5
    varied.policy.diversityWeight = 0.9
    #expect(await cache.cached(for: varied, profile: profile, modelVersion: 1, catalogGeneration: 0) == nil)
}

@Test("Empty bundles are never cached and objective invalidation is exact")
func emptyBundlesAndExactInvalidation() async {
    let cache = RecommendationCacheSystem(capacity: 8)
    let profile = UserMusicProfile()
    let request = RecommendationRequest(consumer: .quickPicks)
    let empty = RecommendationResultBundle(
        results: [],
        objective: .quickPicks,
        modelVersion: 1,
        emptyReason: .noCandidates
    )
    await cache.store(empty, for: request, profile: profile, modelVersion: 1, catalogGeneration: 0)
    #expect(await cache.cached(for: request, profile: profile, modelVersion: 1, catalogGeneration: 0) == nil)

    let quickPicks = RecommendationResultBundle(
        results: [makeResult("a", objective: .quickPicks)],
        objective: .quickPicks,
        modelVersion: 1,
        emptyReason: .none
    )
    let discovery = RecommendationResultBundle(
        results: [makeResult("b", objective: .discovery)],
        objective: .discovery,
        modelVersion: 1,
        emptyReason: .none
    )
    await cache.store(quickPicks, for: request, profile: profile, modelVersion: 1, catalogGeneration: 0)
    let discoveryRequest = RecommendationRequest(consumer: .discover)
    await cache.store(discovery, for: discoveryRequest, profile: profile, modelVersion: 1, catalogGeneration: 0)

    await cache.invalidate(objective: .quickPicks)
    #expect(await cache.cached(for: request, profile: profile, modelVersion: 1, catalogGeneration: 0) == nil)
    #expect(await cache.cached(for: discoveryRequest, profile: profile, modelVersion: 1, catalogGeneration: 0) != nil)
}
