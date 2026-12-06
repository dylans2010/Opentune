import Foundation
import Testing
@testable import OpenSocialKit

@Suite("OpenSocialKit Phase A Foundation Tests")
struct FoundationTests {

    // MARK: - UsernameValidator

    @Test("Username normalization and validation")
    func usernameValidation() throws {
        #expect(UsernameValidator.normalize("  @Dylan.Music_01  ") == "dylan.music_01")
        let valid = try UsernameValidator.validate("  @Open_Tune.99 ")
        #expect(valid == "open_tune.99")

        #expect(throws: SocialError.self) {
            try UsernameValidator.validate("ab")
        }
        #expect(throws: SocialError.self) {
            try UsernameValidator.validate(".leading")
        }
        #expect(throws: SocialError.self) {
            try UsernameValidator.validate("trailing.")
        }
        #expect(throws: SocialError.self) {
            try UsernameValidator.validate("two..dots")
        }
        #expect(throws: SocialError.self) {
            try UsernameValidator.validate("admin")
        }
        #expect(throws: SocialError.self) {
            try UsernameValidator.validate("bad-char!")
        }

        let token = UsernameValidator.generateOpaqueToken(byteCount: 24)
        #expect(token.count >= 32)
        #expect(!token.contains("+") && !token.contains("/") && !token.contains("="))

        let joinCode = UsernameValidator.generateJoinCode(length: 6)
        #expect(joinCode.count == 6)
    }

    // MARK: - FractionalOrderIndex

    @Test("FractionalOrderIndex preserves strict lexicographic ordering")
    func fractionalOrderIndex() throws {
        let first = FractionalOrderIndex.initialKey()
        let beforeFirst = try FractionalOrderIndex.between(nil, first)
        let afterFirst = try FractionalOrderIndex.between(first, nil)
        #expect(beforeFirst < first)
        #expect(first < afterFirst)

        var keys = try FractionalOrderIndex.generateKeys(count: 15, between: nil, and: nil)
        #expect(keys.count == 15)
        for i in 1..<keys.count {
            #expect(keys[i - 1] < keys[i])
        }

        // Repeatedly insert between the same two neighbors to test subdivision depth
        var low = keys[4]
        let high = keys[5]
        for _ in 0..<25 {
            let mid = try FractionalOrderIndex.between(low, high)
            #expect(low < mid)
            #expect(mid < high)
            low = mid
        }

        // Reject inverted bounds
        #expect(throws: SocialError.self) {
            try FractionalOrderIndex.between("z", "a")
        }
        keys.removeAll()
    }

    // MARK: - Additive Codable Models

    @Test("Social models decode additively when optional/newer fields are absent")
    func additiveCodableModels() throws {
        let minimalTrackJSON = #"{"id":"vid123","title":"Song","artist":"Artist"}"#.data(using: .utf8)!
        let decodedTrack = try FirestoreCodableHelpers.makeJSONDecoder().decode(SocialTrackRef.self, from: minimalTrackJSON)
        #expect(decodedTrack.id == "vid123")
        #expect(decodedTrack.videoId == "vid123")
        #expect(decodedTrack.schemaVersion == SocialTrackRef.currentSchemaVersion)
        #expect(decodedTrack.externalLinks.isEmpty)

        let minimalProfileJSON = #"{"id":"user1"}"#.data(using: .utf8)!
        let decodedProfile = try FirestoreCodableHelpers.makeJSONDecoder().decode(SocialUserProfile.self, from: minimalProfileJSON)
        #expect(decodedProfile.id == "user1")
        #expect(decodedProfile.privacy.profileVisibility == .friendsOnly)

        let playbackState = AuthoritativePlaybackState(
            currentEntryId: "entry1",
            currentTrack: decodedTrack,
            isPlaying: true,
            positionSeconds: 10.0,
            playbackRate: 1.5,
            serverTimestampMs: 1_000_000,
            sequenceNumber: 2,
            updatedByUserId: "user1"
        )
        let projected = playbackState.projectedPositionSeconds(atServerTimeMs: 1_004_000)
        #expect(abs(projected - 16.0) < 0.001)
    }

    // MARK: - FirebaseBootstrap Graceful Unconfigured Mode

    @Test("FirebaseBootstrap never crashes when GoogleService-Info.plist is missing")
    @MainActor
    func bootstrapGracefulUnconfigured() {
        let state = FirebaseBootstrap.shared.configure(
            options: FirebaseBootstrapOptions(environment: .production, plistName: "NonExistent-GoogleService-Info")
        )
        if case .unconfigured = state {
            #expect(!state.isReady)
        } else {
            // If Firebase was already configured in this process, state is ready
            #expect(state.isReady)
        }
    }

    // MARK: - ListenerRegistry & Diagnostics

    @Test("ListenerRegistry tracks scopes and cancels cleanly")
    func listenerRegistryLifecycle() async {
        let diagnostics = SocialDiagnostics()
        let registry = ListenerRegistry(diagnostics: diagnostics)

        let cancelCounter = CancelCounter()
        let token1 = await registry.register(scope: "session:abc") {
            Task { await cancelCounter.increment() }
        }
        _ = await registry.register(scope: "session:abc") {
            Task { await cancelCounter.increment() }
        }
        _ = await registry.register(scope: "foreground:presence") {
            Task { await cancelCounter.increment() }
        }

        #expect(await registry.activeCount() == 3)

        await registry.remove(token1)
        #expect(await registry.activeCount() == 2)

        await registry.removeScopes(withPrefix: "session:")
        #expect(await registry.activeCount() == 1)

        await registry.removeAll()
        #expect(await registry.activeCount() == 0)
    }

    // MARK: - RetryPolicy

    @Test("RetryPolicy retries retryable errors and succeeds")
    func retryPolicyRetries() async throws {
        let policy = RetryPolicy(maxAttempts: 3, baseDelaySeconds: 0.01, maxDelaySeconds: 0.05, jitterFraction: 0)
        let counter = CancelCounter()

        let value = try await policy.execute {
            let attempt = await counter.incrementAndGet()
            if attempt < 3 {
                throw SocialError.networkUnavailable
            }
            return "ok"
        }
        #expect(value == "ok")
        #expect(await counter.value() == 3)
    }

    // MARK: - SocialLocalStore & SocialCacheManager

    @Test("SocialLocalStore isolates accounts and clears cleanly on logout")
    func localStoreIsolation() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenSocialKitTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = SocialLocalStore(baseDirectory: tempDir)
        let prefsA = SocialLocalPreferences(enablePresenceBroadcast: false, musicDropDiscoverability: .everyoneNearby)
        try await store.savePreferences(prefsA, for: "userA")
        try await store.savePreferences(SocialLocalPreferences(), for: "userB")

        let loadedA = try await store.loadPreferences(for: "userA")
        let loadedB = try await store.loadPreferences(for: "userB")
        #expect(loadedA.enablePresenceBroadcast == false)
        #expect(loadedA.musicDropDiscoverability == .everyoneNearby)
        #expect(loadedB.enablePresenceBroadcast == true)

        try await store.clearAccount(uid: "userA")
        let resetA = try await store.loadPreferences(for: "userA")
        #expect(resetA.enablePresenceBroadcast == true)
    }

    @Test("SocialCacheManager stores, purges by owner, and reports metrics")
    func cacheManagerLifecycle() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenSocialKitCacheTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cache = SocialCacheManager(cacheDirectory: tempDir)
        let track1 = SocialTrackRef(id: "t1", title: "Hello", artist: "World")
        let track2 = SocialTrackRef(id: "t2", title: "Goodbye", artist: "Universe")
        try await cache.set(track1, forKey: "track:t1", ownerUserId: "user1")
        try await cache.set(track2, forKey: "track:t2", ownerUserId: "user2")

        let fetched = await cache.get(SocialTrackRef.self, forKey: "track:t1")
        #expect(fetched?.id == "t1")
        #expect(await cache.metrics().entryCount == 2)

        await cache.purgeEntries(forUserId: "user1")
        #expect(await cache.get(SocialTrackRef.self, forKey: "track:t1") == nil)
        #expect(await cache.get(SocialTrackRef.self, forKey: "track:t2")?.id == "t2")

        await cache.purgeAll()
        #expect(await cache.metrics().entryCount == 0)
    }

    // MARK: - SocialLogger Redaction

    @Test("SocialLogger redacts query strings, emails, and user IDs")
    func loggerRedaction() {
        let url = URL(string: "https://example.com/audio?token=secret123&sig=abc#frag")
        let redactedURL = SocialLogger.redact(url: url)
        #expect(!redactedURL.contains("secret123"))
        #expect(!redactedURL.contains("frag"))

        let text = SocialLogger.redact(text: "Contact user@example.com at https://api.test/v1?key=xyz")
        #expect(!text.contains("user@example.com"))
        #expect(!text.contains("key=xyz"))

        let uid = SocialLogger.redact(userId: "abcdefghijklmnop")
        #expect(!uid.contains("abcdefghij"))
    }
}

private actor CancelCounter {
    private var count = 0
    func increment() { count += 1 }
    func incrementAndGet() -> Int {
        count += 1
        return count
    }
    func value() -> Int { count }
}
