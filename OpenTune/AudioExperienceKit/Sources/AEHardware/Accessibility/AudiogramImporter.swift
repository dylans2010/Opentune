import Foundation
import AEFoundation

#if canImport(HealthKit) && os(iOS)
@preconcurrency import HealthKit
#endif

public struct AEAudiogramSensitivityPoint: Codable, Sendable, Hashable {
    public var frequencyHz: Double
    public var leftThresholdDBHL: Double?
    public var rightThresholdDBHL: Double?

    public init(frequencyHz: Double, leftThresholdDBHL: Double? = nil, rightThresholdDBHL: Double? = nil) {
        self.frequencyHz = frequencyHz
        self.leftThresholdDBHL = leftThresholdDBHL
        self.rightThresholdDBHL = rightThresholdDBHL
    }

    public var averagedThresholdDBHL: Double? {
        switch (leftThresholdDBHL, rightThresholdDBHL) {
        case let (left?, right?): (left + right) / 2
        case let (left?, nil): left
        case let (nil, right?): right
        default: nil
        }
    }
}

public struct AEAudiogramCurve: Codable, Sendable, Hashable {
    public enum Source: String, Codable, Sendable, Hashable {
        case userEntered
        case healthKit
    }

    public var points: [AEAudiogramSensitivityPoint]
    public var compensationDB: [Double]
    public var source: Source
    public var capturedAt: Date
    public var disclosure: String

    public init(
        points: [AEAudiogramSensitivityPoint],
        compensationDB: [Double],
        source: Source,
        capturedAt: Date = Date()
    ) {
        self.points = points
        self.compensationDB = compensationDB
        self.source = source
        self.capturedAt = capturedAt
        self.disclosure = "Personal listening accommodation based on a hearing test you supplied. "
            + "Not a hearing aid, not a medical device, and not a diagnosis."
    }

    public var maximumCompensationDB: Double {
        compensationDB.map(abs).max() ?? 0
    }

    public var isEmpty: Bool { points.isEmpty || compensationDB.isEmpty }
}

public enum AudiogramImporter {
    public static let standardFrequencies: [Double] = [125, 250, 500, 1_000, 2_000, 4_000, 8_000]
    public static let maximumCompensationDB = 6.0
    public static let referenceThresholdDBHL = 20.0

    public static var isAvailable: Bool {
        #if canImport(HealthKit) && os(iOS)
        return HKHealthStore.isHealthDataAvailable()
        #else
        return false
        #endif
    }

    public static var unavailabilityReason: String {
        #if canImport(HealthKit) && os(iOS)
        return "HealthKit has no audiogram samples available, or access was not granted."
        #else
        return "Audiogram import requires HealthKit on iOS. You can enter thresholds manually instead."
        #endif
    }

    public static func makeCurve(
        from points: [AEAudiogramSensitivityPoint],
        source: AEAudiogramCurve.Source = .userEntered,
        capturedAt: Date = Date()
    ) -> AEAudiogramCurve {
        let sorted = points
            .filter { $0.frequencyHz > 0 && $0.averagedThresholdDBHL != nil }
            .sorted { $0.frequencyHz < $1.frequencyHz }
        let compensationDB = sorted.map { point in
            compensation(forThreshold: point.averagedThresholdDBHL ?? referenceThresholdDBHL)
        }
        return AEAudiogramCurve(
            points: sorted,
            compensationDB: compensationDB,
            source: source,
            capturedAt: capturedAt
        )
    }

    public static func compensation(forThreshold thresholdDBHL: Double) -> Double {
        guard thresholdDBHL.isFinite else { return 0 }
        let gain = max(0, (thresholdDBHL - referenceThresholdDBHL) * 0.5)
        return min(gain, maximumCompensationDB)
    }

    public static func importLatest() async throws(AEError) -> AEAudiogramCurve {
        #if canImport(HealthKit) && os(iOS)
        guard HKHealthStore.isHealthDataAvailable() else {
            throw .capability(unavailabilityReason)
        }
        let store = HKHealthStore()
        let type = HKObjectType.audiogramSampleType()
        try await requestAuthorization(store: store, type: type)
        guard let sample = try await latestSample(store: store, type: type) else {
            throw AEError(code: .notFound, message: "No audiogram was found in Health.")
        }
        let points = sample.sensitivityPoints.map { point in
            AEAudiogramSensitivityPoint(
                frequencyHz: point.frequency.doubleValue(for: .hertz()),
                leftThresholdDBHL: point.leftEarSensitivity?.doubleValue(for: .decibelHearingLevel()),
                rightThresholdDBHL: point.rightEarSensitivity?.doubleValue(for: .decibelHearingLevel())
            )
        }
        return makeCurve(from: points, source: .healthKit)
        #else
        throw .capability(unavailabilityReason)
        #endif
    }

    #if canImport(HealthKit) && os(iOS)
    private static func requestAuthorization(store: HKHealthStore, type: HKAudiogramSampleType) async throws(AEError) {
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                store.requestAuthorization(toShare: [], read: [type]) { success, error in
                    if let error {
                        continuation.resume(throwing: AEError(
                            code: .capabilityUnavailable,
                            message: "Health authorization failed: \(error.localizedDescription)"
                        ))
                    } else if !success {
                        continuation.resume(throwing: AEError(
                            code: .capabilityUnavailable,
                            message: "Health authorization was not granted."
                        ))
                    } else {
                        continuation.resume()
                    }
                }
            }
        } catch let error as AEError {
            throw error
        } catch {
            throw AEError(code: .capabilityUnavailable, message: "Health authorization failed: \(error.localizedDescription)")
        }
    }

    private static func latestSample(store: HKHealthStore, type: HKAudiogramSampleType) async throws(AEError) -> HKAudiogramSample? {
        do {
            return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<HKAudiogramSample?, any Error>) in
                let query = HKSampleQuery(
                    sampleType: type,
                    predicate: nil,
                    limit: 1,
                    sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]
                ) { _, samples, error in
                    if let error {
                        continuation.resume(throwing: AEError(
                            code: .ioFailure,
                            message: "Audiogram query failed: \(error.localizedDescription)"
                        ))
                        return
                    }
                    continuation.resume(returning: samples?.first as? HKAudiogramSample)
                }
                store.execute(query)
            }
        } catch let error as AEError {
            throw error
        } catch {
            throw AEError(code: .ioFailure, message: "Audiogram query failed: \(error.localizedDescription)")
        }
    }
    #endif
}
