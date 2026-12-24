import Foundation

/// One measured AdKit operation. Samples are short lived and contain no user
/// data.
public struct AKAdPerformanceSample: Codable, Sendable, Equatable {
    public enum Operation: String, Codable, Sendable {
        case load
        case presentation
        case audioPlayback
    }

    public let operation: Operation
    public let duration: TimeInterval
    public let providerID: String?
    public let at: Date

    public init(operation: Operation, duration: TimeInterval, providerID: String? = nil, at: Date = Date()) {
        self.operation = operation
        self.duration = duration
        self.providerID = providerID
        self.at = at
    }
}

/// Keeps a small bounded set of timings and forwards samples to the host's
/// performance monitoring infrastructure through an injected closure.
public actor AKAdPerformanceMonitor {
    public typealias Reporter = @Sendable (AKAdPerformanceSample) -> Void

    private var samples: [AKAdPerformanceSample] = []
    private var reporter: Reporter?
    private let maximumSamples = 64

    public init() {}

    public func setReporter(_ reporter: Reporter?) {
        self.reporter = reporter
    }

    public func recordLoad(duration: TimeInterval, providerID: String?) {
        record(AKAdPerformanceSample(operation: .load, duration: max(0, duration), providerID: providerID))
    }

    public func recordPresentation(duration: TimeInterval, providerID: String?) {
        record(AKAdPerformanceSample(operation: .presentation, duration: max(0, duration), providerID: providerID))
    }

    public func recordAudioPlayback(duration: TimeInterval, providerID: String?) {
        record(AKAdPerformanceSample(operation: .audioPlayback, duration: max(0, duration), providerID: providerID))
    }

    public func snapshot() -> [AKAdPerformanceSample] {
        samples
    }

    public func reset() {
        samples.removeAll()
    }

    private func record(_ sample: AKAdPerformanceSample) {
        samples.append(sample)
        if samples.count > maximumSamples {
            samples.removeFirst(samples.count - maximumSamples)
        }
        reporter?(sample)
    }
}
