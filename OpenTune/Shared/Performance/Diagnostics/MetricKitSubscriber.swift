import Darwin
import Foundation
import OpenTuneCore
#if canImport(MetricKit)
import MetricKit
#endif

struct DiagnosticTelemetrySummary: Codable, Equatable, Sendable {
    var payloadCount: Int = 0
    var diagnosticPayloadCount: Int = 0
    var crashCount: Int = 0
    var hangCount: Int = 0
    var cpuExceptionCount: Int = 0
    var diskWriteExceptionCount: Int = 0
    var peakMemoryBytes: Int64 = 0
    var cumulativeCPUMilliseconds: Int64 = 0
    var cumulativeLogicalWritesBytes: Int64 = 0
    var lastUpdatedAt: Date?
    var averageTimeToFirstDrawMilliseconds: Double?
    var averageResumeMilliseconds: Double?
    var scrollHitchMillisecondsPerSecond: Double?
    var cumulativeHangMilliseconds: Int64 = 0
    var memoryLimitExitCount: Int = 0
    var watchdogExitCount: Int = 0
    var abnormalExitCount: Int = 0
    var backgroundTaskTimeoutExitCount: Int = 0

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        payloadCount = try c.decodeIfPresent(Int.self, forKey: .payloadCount) ?? 0
        diagnosticPayloadCount = try c.decodeIfPresent(Int.self, forKey: .diagnosticPayloadCount) ?? 0
        crashCount = try c.decodeIfPresent(Int.self, forKey: .crashCount) ?? 0
        hangCount = try c.decodeIfPresent(Int.self, forKey: .hangCount) ?? 0
        cpuExceptionCount = try c.decodeIfPresent(Int.self, forKey: .cpuExceptionCount) ?? 0
        diskWriteExceptionCount = try c.decodeIfPresent(Int.self, forKey: .diskWriteExceptionCount) ?? 0
        peakMemoryBytes = try c.decodeIfPresent(Int64.self, forKey: .peakMemoryBytes) ?? 0
        cumulativeCPUMilliseconds = try c.decodeIfPresent(Int64.self, forKey: .cumulativeCPUMilliseconds) ?? 0
        cumulativeLogicalWritesBytes = try c.decodeIfPresent(Int64.self, forKey: .cumulativeLogicalWritesBytes) ?? 0
        lastUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .lastUpdatedAt)
        averageTimeToFirstDrawMilliseconds = try c.decodeIfPresent(Double.self, forKey: .averageTimeToFirstDrawMilliseconds)
        averageResumeMilliseconds = try c.decodeIfPresent(Double.self, forKey: .averageResumeMilliseconds)
        scrollHitchMillisecondsPerSecond = try c.decodeIfPresent(Double.self, forKey: .scrollHitchMillisecondsPerSecond)
        cumulativeHangMilliseconds = try c.decodeIfPresent(Int64.self, forKey: .cumulativeHangMilliseconds) ?? 0
        memoryLimitExitCount = try c.decodeIfPresent(Int.self, forKey: .memoryLimitExitCount) ?? 0
        watchdogExitCount = try c.decodeIfPresent(Int.self, forKey: .watchdogExitCount) ?? 0
        abnormalExitCount = try c.decodeIfPresent(Int.self, forKey: .abnormalExitCount) ?? 0
        backgroundTaskTimeoutExitCount = try c.decodeIfPresent(Int.self, forKey: .backgroundTaskTimeoutExitCount) ?? 0
    }
}

final class MetricKitSubscriber: NSObject, @unchecked Sendable {
    static let shared = MetricKitSubscriber()

    private let lock = NSLock()
    private let fileURL: URL
    private var summaryData: DiagnosticTelemetrySummary

    private override init() {
        self.fileURL = OpenTuneCacheLocations.disposableRoot.appendingPathComponent("metrickit-summary.json")
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(DiagnosticTelemetrySummary.self, from: data) {
            self.summaryData = decoded
        } else {
            self.summaryData = DiagnosticTelemetrySummary()
        }
        super.init()
    }

    func start() {
        #if canImport(MetricKit)
        MXMetricManager.shared.add(self)
        #endif
    }

    func summary() -> DiagnosticTelemetrySummary {
        lock.withLock { summaryData }
    }

    static func currentResidentMemoryBytes() -> Int64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        return Int64(info.resident_size)
    }

    private func persist(_ updated: DiagnosticTelemetrySummary) {
        lock.withLock {
            summaryData = updated
        }
        guard let data = try? JSONEncoder().encode(updated) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

#if canImport(MetricKit)
extension MetricKitSubscriber {
    fileprivate static func sampleCount(of histogram: MXHistogram<UnitDuration>) -> Int {
        var total = 0
        let enumerator = histogram.bucketEnumerator
        while let bucket = enumerator.nextObject() as? MXHistogramBucket<UnitDuration> {
            total += bucket.bucketCount
        }
        return total
    }

    fileprivate static func average(of histogram: MXHistogram<UnitDuration>) -> Double? {
        var weighted = 0.0
        var total = 0
        let enumerator = histogram.bucketEnumerator
        while let bucket = enumerator.nextObject() as? MXHistogramBucket<UnitDuration> {
            let start = bucket.bucketStart.converted(to: .milliseconds).value
            let end = bucket.bucketEnd.converted(to: .milliseconds).value
            weighted += (start + end) / 2 * Double(bucket.bucketCount)
            total += bucket.bucketCount
        }
        return total > 0 ? weighted / Double(total) : nil
    }
}

extension MetricKitSubscriber: MXMetricManagerSubscriber {
    func didReceive(_ payloads: [MXMetricPayload]) {
        guard !payloads.isEmpty else { return }
        var next = summary()
        for payload in payloads {
            next.payloadCount += 1
            if let mem = payload.memoryMetrics {
                let peak = Int64(mem.peakMemoryUsage.converted(to: .bytes).value)
                next.peakMemoryBytes = max(next.peakMemoryBytes, peak)
            }
            if let cpu = payload.cpuMetrics {
                let ms = Int64(cpu.cumulativeCPUTime.converted(to: .milliseconds).value)
                next.cumulativeCPUMilliseconds += max(0, ms)
            }
            if let disk = payload.diskIOMetrics {
                let bytes = Int64(disk.cumulativeLogicalWrites.converted(to: .bytes).value)
                next.cumulativeLogicalWritesBytes += max(0, bytes)
            }
            if let launch = payload.applicationLaunchMetrics {
                if let average = Self.average(of: launch.histogrammedTimeToFirstDraw) {
                    next.averageTimeToFirstDrawMilliseconds = average
                }
                if let average = Self.average(of: launch.histogrammedApplicationResumeTime) {
                    next.averageResumeMilliseconds = average
                }
            }
            if let animation = payload.animationMetrics {
                next.scrollHitchMillisecondsPerSecond = animation.scrollHitchTimeRatio.value
            }
            if let responsiveness = payload.applicationResponsivenessMetrics,
               let average = Self.average(of: responsiveness.histogrammedApplicationHangTime) {
                let samples = Self.sampleCount(of: responsiveness.histogrammedApplicationHangTime)
                next.cumulativeHangMilliseconds += Int64(average * Double(samples))
            }
            if let exits = payload.applicationExitMetrics {
                let foreground = exits.foregroundExitData
                let background = exits.backgroundExitData
                next.memoryLimitExitCount += foreground.cumulativeMemoryResourceLimitExitCount
                    + background.cumulativeMemoryResourceLimitExitCount + background.cumulativeMemoryPressureExitCount
                next.watchdogExitCount += foreground.cumulativeAppWatchdogExitCount + background.cumulativeAppWatchdogExitCount
                next.abnormalExitCount += foreground.cumulativeAbnormalExitCount + background.cumulativeAbnormalExitCount
                next.backgroundTaskTimeoutExitCount += background.cumulativeBackgroundTaskAssertionTimeoutExitCount
            }
        }
        next.lastUpdatedAt = Date()
        persist(next)
        OpenTuneLog.diagnostics.info("Received \(payloads.count, privacy: .public) MetricKit metric payload(s)")
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        guard !payloads.isEmpty else { return }
        var next = summary()
        for payload in payloads {
            next.diagnosticPayloadCount += 1
            next.crashCount += payload.crashDiagnostics?.count ?? 0
            next.hangCount += payload.hangDiagnostics?.count ?? 0
            next.cpuExceptionCount += payload.cpuExceptionDiagnostics?.count ?? 0
            next.diskWriteExceptionCount += payload.diskWriteExceptionDiagnostics?.count ?? 0
        }
        next.lastUpdatedAt = Date()
        persist(next)
        OpenTuneLog.diagnostics.notice("Received \(payloads.count, privacy: .public) MetricKit diagnostic payload(s)")
    }
}
#endif
