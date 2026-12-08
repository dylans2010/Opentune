import Foundation
import Synchronization
import Testing
@testable import SonicKit

private final class RenderCounter: Sendable {
    private let count = Mutex(0)
    var value: Int { count.withLock { $0 } }

    var renderer: SonicAudioCache.Renderer {
        { [self] cue, sampleRate in
            count.withLock { $0 += 1 }
            let frames = 2000 + cue.cacheName.count
            let wave = OscillatorEngine(sampleRate: sampleRate).render(.sine, frequency: 330, frameCount: frames)
            return SonicBuffer(left: wave, right: wave.reversed(), sampleRate: sampleRate)
        }
    }
}

private func temporaryDirectory() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("SonicKitTests-\(UUID().uuidString)", isDirectory: true)
}

@Suite struct CacheTests {
    @Test func rendersOnceAndThenServesFromMemory() async {
        let counter = RenderCounter()
        let cache = SonicAudioCache(configuration: SonicConfiguration(persistentCacheDirectory: nil), renderer: counter.renderer)
        #expect(cache.cached(.completionChord) == nil)
        let first = await cache.storage(for: .completionChord)
        let second = await cache.storage(for: .completionChord)
        #expect(first === second)
        #expect(cache.cached(.completionChord) === first)
        #expect(counter.value == 1)
    }

    @Test func simultaneousRequestsShareOneRender() async {
        let counter = RenderCounter()
        let cache = SonicAudioCache(configuration: SonicConfiguration(persistentCacheDirectory: nil), renderer: counter.renderer)
        async let first = cache.storage(for: .motifNote(0))
        async let second = cache.storage(for: .motifNote(0))
        async let third = cache.storage(for: .motifNote(0))
        let all = await [first, second, third]
        #expect(all[0] === all[1] && all[1] === all[2])
        #expect(counter.value == 1)
    }

    @Test func audioPersistsAndComesBackIdentical() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = SonicConfiguration(sampleRate: 44_100, persistentCacheDirectory: directory)
        let counter = RenderCounter()
        let rendered = await SonicAudioCache(configuration: configuration, renderer: counter.renderer).storage(for: .pageReveal(1))
        let file = directory.appendingPathComponent("v\(SonicConfiguration.synthesisVersion)-44100/page-reveal-1.sonic")
        #expect(FileManager.default.fileExists(atPath: file.path))

        // A new cache, as after a relaunch, reads it back without rendering.
        let reloaded = await SonicAudioCache(configuration: configuration, renderer: counter.renderer).storage(for: .pageReveal(1))
        #expect(counter.value == 1)
        #expect(reloaded.buffer == rendered.buffer)
    }

    @Test func purgingMemoryKeepsWhatIsOnDisk() async {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let counter = RenderCounter()
        let cache = SonicAudioCache(configuration: SonicConfiguration(persistentCacheDirectory: directory), renderer: counter.renderer)
        _ = await cache.storage(for: .completionRise)
        cache.purgeMemory()
        #expect(cache.cached(.completionRise) == nil)
        _ = await cache.storage(for: .completionRise)
        #expect(counter.value == 1)
    }

    @Test func removingPersistedAudioLeavesNothingBehind() async {
        let directory = temporaryDirectory()
        let counter = RenderCounter()
        let cache = SonicAudioCache(configuration: SonicConfiguration(persistentCacheDirectory: directory), renderer: counter.renderer)
        // Asked for while a render is still under way: it waits for the write.
        async let pending = cache.storage(for: .completionChord)
        _ = await cache.storage(for: .completionRise)
        await cache.removePersistedAudio()
        _ = await pending
        await cache.removePersistedAudio()
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        // What is in memory still plays.
        #expect(cache.cached(.completionRise) != nil)
    }

    @Test(arguments: ["truncated", "altered", "garbage", "empty"])
    func aDamagedFileIsRenderedAgainAndReplaced(damage: String) async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = SonicConfiguration(persistentCacheDirectory: directory)
        let counter = RenderCounter()
        let original = await SonicAudioCache(configuration: configuration, renderer: counter.renderer).storage(for: .motifNote(2))
        let file = try #require(SonicAudioCache(configuration: configuration).directory)
            .appendingPathComponent("motif-note-2.sonic")
        var data = try Data(contentsOf: file)
        switch damage {
        case "truncated": data = data.prefix(data.count / 2)
        case "altered": data[data.count - 5] ^= 0xFF
        case "garbage": data = Data("not audio at all".utf8)
        default: data = Data()
        }
        try data.write(to: file)

        let recovered = await SonicAudioCache(configuration: configuration, renderer: counter.renderer).storage(for: .motifNote(2))
        #expect(counter.value == 2)
        #expect(recovered.buffer == original.buffer)
        #expect(SonicAudioCache.decode(try Data(contentsOf: file), sampleRate: configuration.sampleRate) == original.buffer)
    }

    @Test func audioFromAnotherConfigurationIsRemovedAndNeverRead() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = FileManager.default
        let stale = directory.appendingPathComponent("v0-48000", isDirectory: true)
        try manager.createDirectory(at: stale, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: stale.appendingPathComponent("signature.sonic"))

        let counter = RenderCounter()
        _ = await SonicAudioCache(
            configuration: SonicConfiguration(sampleRate: 44_100, persistentCacheDirectory: directory),
            renderer: counter.renderer
        ).storage(for: .signature)
        #expect(!manager.fileExists(atPath: stale.path))

        // Another sample rate is another configuration: rendered afresh, and
        // the 44.1 kHz audio is cleared out in turn.
        _ = await SonicAudioCache(
            configuration: SonicConfiguration(sampleRate: 48_000, persistentCacheDirectory: directory),
            renderer: counter.renderer
        ).storage(for: .signature)
        #expect(counter.value == 2)
        #expect(try manager.contentsOfDirectory(atPath: directory.path) == ["v\(SonicConfiguration.synthesisVersion)-48000"])
    }

    @Test func fileFormatRejectsWhatItDidNotWrite() {
        let buffer = SonicBuffer(left: [0, 0.25, -0.5, 1], right: [0.1, 0.2, 0.3, 0.4], sampleRate: 48_000)
        let data = SonicAudioCache.encode(buffer)
        #expect(SonicAudioCache.decode(data, sampleRate: 48_000) == buffer)
        #expect(SonicAudioCache.decode(data, sampleRate: 44_100) == nil)
        var otherVersion = data
        otherVersion[4] &+= 1
        #expect(SonicAudioCache.decode(otherVersion, sampleRate: 48_000) == nil)
        var notFinite = SonicBuffer(left: [0, .nan], right: [0, 0], sampleRate: 48_000)
        #expect(SonicAudioCache.decode(SonicAudioCache.encode(notFinite), sampleRate: 48_000) == nil)
        notFinite.left[1] = .infinity
        #expect(!notFinite.isFinite)
    }

    @Test func preparingStopsWhenCancelled() async {
        let counter = RenderCounter()
        let cache = SonicAudioCache(configuration: SonicConfiguration(persistentCacheDirectory: nil), renderer: counter.renderer)
        let task = Task { await cache.prepare(SonicCue.onboarding) }
        task.cancel()
        await task.value
        #expect(counter.value < SonicCue.onboarding.count)
        await cache.prepare([.completionRise, .completionChord])
        #expect(cache.cached(.completionChord) != nil)
    }

    @Test func configurationKeepsToRatesItCanSynthesizeFor() {
        #expect(SonicConfiguration(sampleRate: 44_100).sampleRate == 44_100)
        #expect(SonicConfiguration(sampleRate: 16_000).sampleRate == 48_000)
        #expect(SonicConfiguration(sampleRate: 0).sampleRate == 48_000)
        #expect(SonicConfiguration(sampleRate: 48_000).fingerprint == "v\(SonicConfiguration.synthesisVersion)-48000")
        #expect(SonicConfiguration.defaultCacheDirectory?.path.hasSuffix("Application Support/OpenTune/SonicKit") == true)
    }
}
