import Foundation
import OpenTuneCore
import os.log

typealias AXSpeechCoordinator = DJVoicePlaybackCoordinator
typealias AXVoiceEngine = DJVoiceManager
typealias AXVoiceCacheManager = DJVoiceCacheManager

struct AXAudioDuckingEngine {
    let duckingAmount: Double
    let duckFadeIn: TimeInterval
    let restoreDuration: TimeInterval

    init(profile: DJVoiceProfile, fadeInOverride: TimeInterval? = nil) {
        duckingAmount = profile.ducking
        duckFadeIn = fadeInOverride ?? TimeInterval(profile.duckFadeIn)
        restoreDuration = TimeInterval(profile.restoreDuration)
    }

    var duckTarget: Float { Float(1.0 - duckingAmount) }
    var shouldDuck: Bool { duckTarget < 1 }
}

@MainActor
final class AXAudioCoordinator {
    static let shared = AXAudioCoordinator()

    private init() {}

    func duckingEngine(for profile: DJVoiceProfile) -> AXAudioDuckingEngine {
        AXAudioDuckingEngine(profile: profile)
    }

    func duckMusic(player: Player, engine: AXAudioDuckingEngine) async {
        guard engine.shouldDuck, player.isPlaying else { return }
        player.setDJVoiceDuckFactor(engine.duckTarget, animated: true, duration: engine.duckFadeIn)
        if engine.duckFadeIn > 0 {
            try? await Task.sleep(for: .seconds(engine.duckFadeIn))
        }
    }

    func restoreMusic(player: Player?, engine: AXAudioDuckingEngine) {
        player?.restoreDJVoiceDuck(duration: engine.restoreDuration)
    }
}

actor AXRecoveryEngine {
    struct Policy: Sendable {
        var maxAttempts: Int
        var baseDelay: TimeInterval
        var maxDelay: TimeInterval
    }

    static let shared = AXRecoveryEngine()
    static let speechPolicy = Policy(maxAttempts: 3, baseDelay: 8, maxDelay: 90)
    static let trackPolicy = Policy(maxAttempts: 2, baseDelay: 2, maxDelay: 15)

    private var failures: [String: (count: Int, nextAllowedAt: Date)] = [:]

    func canAttempt(_ key: String, policy: Policy) -> Bool {
        guard let record = failures[key] else { return true }
        guard record.count < policy.maxAttempts else { return false }
        return Date() >= record.nextAllowedAt
    }

    func recordFailure(_ key: String, policy: Policy) {
        var record = failures[key] ?? (0, .distantPast)
        record.count += 1
        record.nextAllowedAt = Date().addingTimeInterval(
            min(policy.maxDelay, policy.baseDelay * pow(2, Double(record.count - 1)))
        )
        failures[key] = record
    }

    func recordSuccess(_ key: String) {
        failures[key] = nil
    }

    func reset() {
        failures.removeAll()
    }
}

final class AXDiagnosticsEngine: @unchecked Sendable {
    static let shared = AXDiagnosticsEngine()

    private let lock = NSLock()
    private var counters: [String: Int] = [:]
    private var samples: [String: [TimeInterval]] = [:]
    private let log = OSLog(subsystem: "com.opentune.ios", category: "AXDiagnostics")

    private init() {}

    func increment(_ counter: String) {
        lock.lock()
        counters[counter, default: 0] += 1
        lock.unlock()
        os_log(.debug, log: log, "%{public}s incremented", counter)
    }

    func recordLatency(_ name: String, seconds: TimeInterval) {
        guard seconds.isFinite, seconds >= 0 else { return }
        lock.lock()
        var values = samples[name] ?? []
        values.append(seconds)
        if values.count > 200 { values.removeFirst(values.count - 200) }
        samples[name] = values
        lock.unlock()
    }

    func value(_ counter: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return counters[counter] ?? 0
    }

    func averageLatency(_ name: String) -> TimeInterval? {
        lock.lock()
        defer { lock.unlock() }
        guard let values = samples[name], !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    func snapshot() -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        var report: [String: String] = [:]
        for (key, value) in counters { report[key] = "\(value)" }
        for (key, values) in samples where !values.isEmpty {
            let avg = values.reduce(0, +) / Double(values.count)
            report[key] = String(format: "%.2fs avg (%d)", avg, values.count)
        }
        return report
    }

    func reset() {
        lock.lock()
        counters.removeAll()
        samples.removeAll()
        lock.unlock()
    }
}
