import Foundation
import AEFoundation

/// Loads a SOFA (AES69) free-field HRIR dataset.
///
/// Only the free-field HRIR conventions are supported. The reader is deliberately strict: a dataset
/// whose layout or datatype falls outside the supported HDF5 subset fails with a precise error rather
/// than producing silent zeros.
public enum SOFADatasetLoader {
    public struct Metadata: Sendable, Hashable {
        public var conventions: String
        public var version: String
        public var sampleRate: Double
        public var directionCount: Int
        public var irLength: Int
        public var hasDelays: Bool
    }

    /// Loads a SOFA file from disk. No dataset is bundled with the SDK; callers supply one.
    public static func load(url: URL) throws(AEError) -> AEHRIRSet {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        guard size > 0, size <= 256 * 1024 * 1024 else {
            throw AEError(code: .limitExceeded, message: "SOFA file is empty or larger than 256 MB.")
        }
        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw AEError.io("Unable to read \(url.lastPathComponent).", url: url)
        }
        return try load(data: data, fileName: url.lastPathComponent)
    }

    public static func load(data: Data, fileName: String = "hrtf.sofa") throws(AEError) -> AEHRIRSet {
        let reader = try HDF5Reader(data: data)

        guard let irValue = try firstDataset(
            reader: reader,
            paths: ["Data/IR", "Data.IR", "IR"]
        ) else {
            throw AEError(code: .notFound, message: "SOFA file has no Data.IR dataset.")
        }
        guard let ir = irValue.doubles, irValue.dimensions.count == 3 else {
            throw AEError(code: .unsupportedFormat, message: "SOFA Data.IR must be a three-dimensional numeric dataset.")
        }
        let directionCount = irValue.dimensions[0]
        let receiverCount = irValue.dimensions[1]
        let irLength = irValue.dimensions[2]
        guard directionCount > 0, irLength > 0 else {
            throw AEError(code: .malformedContainer, message: "SOFA Data.IR has an empty dimension.")
        }
        guard receiverCount == 2 else {
            throw AEError(
                code: .unsupportedFormat,
                message: "SOFA Data.IR has \(receiverCount) receivers; binaural rendering requires exactly 2."
            )
        }
        guard irLength <= 4_096 else {
            throw AEError(code: .limitExceeded, message: "SOFA HRIR length \(irLength) exceeds 4096 samples.")
        }
        guard ir.count == directionCount * receiverCount * irLength else {
            throw AEError(code: .malformedContainer, message: "SOFA Data.IR element count does not match its dimensions.")
        }
        guard ir.allSatisfy({ $0.isFinite }) else {
            throw AEError(code: .malformedContainer, message: "SOFA Data.IR contains non-finite samples.")
        }

        guard let samplingRateValue = try firstDataset(
            reader: reader,
            paths: ["Data/SamplingRate", "Data.SamplingRate"]
        ), let sampleRates = samplingRateValue.doubles, let firstRate = sampleRates.first, firstRate > 0
        else {
            throw AEError(code: .notFound, message: "SOFA file has no Data.SamplingRate dataset.")
        }

        guard let positionValue = try firstDataset(
            reader: reader,
            paths: ["SourcePosition/SourcePosition", "SourcePosition.SourcePosition"]
        ), let positions = positionValue.doubles, positionValue.dimensions.count == 2 else {
            throw AEError(code: .notFound, message: "SOFA file has no SourcePosition dataset.")
        }
        let columns = positionValue.dimensions[1]
        guard columns >= 2, positions.count >= directionCount * columns else {
            throw AEError(code: .malformedContainer, message: "SOFA SourcePosition does not match the IR direction count.")
        }
        guard positionValue.dimensions[0] == directionCount else {
            throw AEError(
                code: .malformedContainer,
                message: "SOFA SourcePosition has \(positionValue.dimensions[0]) directions; Data.IR has \(directionCount)."
            )
        }

        var directions: [AESphericalPosition] = []
        directions.reserveCapacity(directionCount)
        for index in 0..<directionCount {
            let base = index * columns
            // SOFA source positions are spherical: azimuth (degrees, counter-clockwise positive),
            // elevation (degrees), radius (metres). The SDK's azimuth is positive to the right.
            let sofaAzimuth = positions[base]
            let elevation = columns > 1 ? positions[base + 1] : 0
            let radius = columns > 2 && positions[base + 2] > 0 ? positions[base + 2] : 1
            guard sofaAzimuth.isFinite, elevation.isFinite, elevation >= -90.5, elevation <= 90.5 else {
                throw AEError(code: .malformedContainer, message: "SOFA SourcePosition \(index) is out of range.")
            }
            directions.append(AESphericalPosition(
                azimuthDegrees: AECoordinates.wrapDegrees(-sofaAzimuth),
                elevationDegrees: min(max(elevation, -90), 90),
                distanceMeters: min(max(radius, AESphericalPosition.minimumDistance), AESphericalPosition.maximumDistance)
            ))
        }

        var delays: [Float]?
        if let delayValue = try firstDataset(reader: reader, paths: ["Data/Delay", "Data.Delay"]),
           let delayNumbers = delayValue.doubles,
           delayNumbers.count == directionCount * 2 {
            delays = delayNumbers.map(Float.init)
        }

        let taps = nextPowerOfTwo(irLength)
        var impulseResponses = [Float](repeating: 0, count: directionCount * 2 * taps)
        for direction in 0..<directionCount {
            for receiver in 0..<2 {
                let sourceBase = (direction * 2 + receiver) * irLength
                let targetBase = (direction * 2 + receiver) * taps
                for tap in 0..<irLength {
                    impulseResponses[targetBase + tap] = Float(ir[sourceBase + tap])
                }
            }
        }

        let conventions = stringAttribute(reader: reader, path: "", names: ["Conventions", "SOFAConventions"])
            ?? "SOFA HRIR dataset"
        let metadataName = "\(conventions) · \(fileName)"
        return try AEHRIRSet(
            provenance: .measured(
                dataset: metadataName,
                license: "User-supplied dataset. Verify its license before redistribution."
            ),
            sampleRate: firstRate,
            directions: directions,
            taps: taps,
            impulseResponses: impulseResponses,
            delays: delays
        )
    }

    /// Reads metadata without building the HRIR set; useful for an import preview.
    public static func metadata(data: Data) throws(AEError) -> Metadata {
        let reader = try HDF5Reader(data: data)
        guard let irValue = try firstDataset(reader: reader, paths: ["Data/IR", "Data.IR", "IR"]),
              irValue.dimensions.count == 3
        else {
            throw AEError(code: .notFound, message: "SOFA file has no Data.IR dataset.")
        }
        let rate = try firstDataset(reader: reader, paths: ["Data/SamplingRate", "Data.SamplingRate"])?
            .doubles?.first ?? 0
        let delay = try firstDataset(reader: reader, paths: ["Data/Delay", "Data.Delay"])
        return Metadata(
            conventions: stringAttribute(reader: reader, path: "", names: ["Conventions", "SOFAConventions"]) ?? "SOFA",
            version: stringAttribute(reader: reader, path: "", names: ["Version"]) ?? "1.0",
            sampleRate: rate,
            directionCount: irValue.dimensions[0],
            irLength: irValue.dimensions[2],
            hasDelays: delay != nil
        )
    }

    // MARK: Helpers

    private static func firstDataset(reader: HDF5Reader, paths: [String]) throws(AEError) -> HDF5Value? {
        for path in paths {
            // Only skip paths that do not exist; a present but unsupported dataset must surface its error.
            guard (try? reader.objectHeaderAddress(path: path)) != nil else { continue }
            return try reader.dataset(at: path)
        }
        return nil
    }

    private static func stringAttribute(reader: HDF5Reader, path: String, names: [String]) -> String? {
        for name in names {
            guard let value = try? reader.attribute(at: path, name: name) else { continue }
            if let string = value.string { return string }
        }
        return nil
    }

    private static func nextPowerOfTwo(_ value: Int) -> Int {
        var result = 8
        while result < value { result <<= 1 }
        return result
    }
}
