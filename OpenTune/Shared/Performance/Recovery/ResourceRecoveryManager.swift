import Foundation

struct BackoffPolicy: Equatable, Sendable {
    var maxAttempts: Int = 4
    var baseDelay: TimeInterval = 0.5
    var maxDelay: TimeInterval = 30
    var multiplier: Double = 2
    var jitter: Double = 0.25

    func delay(afterAttempt attempt: Int, random: Double = Double.random(in: 0...1)) -> TimeInterval? {
        guard attempt >= 1, attempt < maxAttempts else { return nil }
        let exponential = min(maxDelay, baseDelay * pow(max(1, multiplier), Double(attempt - 1)))
        let spread = exponential * min(max(jitter, 0), 1)
        return max(0, exponential - spread + spread * 2 * min(max(random, 0), 1))
    }

    static let standard = BackoffPolicy()
    static let patient = BackoffPolicy(maxAttempts: 5, baseDelay: 2, maxDelay: 120)
}

struct RecoveryRecord: Equatable, Sendable {
    var attempts = 0
    var recoveries = 0
    var failures = 0
    var lastOutcomeSucceeded: Bool?
}

actor ResourceRecoveryManager {
    private var records: [String: RecoveryRecord] = [:]
    private var inFlight: [String: Task<Bool, Never>] = [:]
    private let sleep: @Sendable (TimeInterval) async -> Void

    init(sleep: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }) {
        self.sleep = sleep
    }

    func recover(
        _ resource: String,
        policy: BackoffPolicy = .standard,
        attempt operation: @escaping @Sendable (_ attempt: Int) async -> Bool
    ) async -> Bool {
        if let existing = inFlight[resource] { return await existing.value }
        let sleep = self.sleep
        let task = Task { [weak self] () -> Bool in
            var attempt = 1
            while !Task.isCancelled {
                await self?.noteAttempt(resource)
                if await operation(attempt) { return true }
                guard let delay = policy.delay(afterAttempt: attempt) else { return false }
                await sleep(delay)
                attempt += 1
            }
            return false
        }
        inFlight[resource] = task
        let succeeded = await task.value
        inFlight[resource] = nil
        var record = records[resource] ?? RecoveryRecord()
        if succeeded { record.recoveries += 1 } else { record.failures += 1 }
        record.lastOutcomeSucceeded = succeeded
        records[resource] = record
        return succeeded
    }

    func cancelRecovery(of resource: String) {
        inFlight[resource]?.cancel()
    }

    func record(for resource: String) -> RecoveryRecord {
        records[resource] ?? RecoveryRecord()
    }

    func allRecords() -> [String: RecoveryRecord] { records }

    private func noteAttempt(_ resource: String) {
        records[resource, default: RecoveryRecord()].attempts += 1
    }
}
