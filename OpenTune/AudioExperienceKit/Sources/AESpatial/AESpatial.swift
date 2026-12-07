import Foundation
import AEFoundation
import AEFormat
import CAEDSP

// MARK: - Configuration

/// Spatial rendering configuration bound to user preferences.
public struct AESpatialConfiguration: Codable, Sendable, Hashable {
    public var order: Int
    public var maximumDiscreteObjects: Int
    public var distanceModel: AEDistanceModel
    public var upmix: AEStereoUpmixConfiguration
    public var hrtfProfileID: String?
    public var headphoneProfileID: String?
    public var headTrackingEnabled: Bool

    public init(
        order: Int = 2,
        maximumDiscreteObjects: Int = 32,
        distanceModel: AEDistanceModel = AEDistanceModel(),
        upmix: AEStereoUpmixConfiguration = AEStereoUpmixConfiguration(),
        hrtfProfileID: String? = nil,
        headphoneProfileID: String? = nil,
        headTrackingEnabled: Bool = false
    ) {
        self.order = min(max(order, 1), 3)
        self.maximumDiscreteObjects = min(max(maximumDiscreteObjects, 0), AELimits.maximumObjectCount)
        self.distanceModel = distanceModel
        self.upmix = upmix
        self.hrtfProfileID = hrtfProfileID
        self.headphoneProfileID = headphoneProfileID
        self.headTrackingEnabled = headTrackingEnabled
    }
}

/// One rendered spatial session's metadata, kept separate from audio data.
public struct AESpatialRenderSummary: Codable, Sendable, Hashable {
    public var order: Int
    public var objectCount: Int
    public var discreteObjectCount: Int
    public var foldedObjectCount: Int
    public var provenance: AEImmersiveProvenance
    public var usesMeasuredHRTF: Bool
}

// MARK: - Engine

/// Offline spatial rendering engine.
///
/// All methods are deterministic: the same scene, audio and configuration always produce the same
/// samples. Real-time hosting lives in the playback tier.
public actor AESpatialEngine {
    public let configuration: AESpatialConfiguration

    public init(configuration: AESpatialConfiguration = AESpatialConfiguration()) {
        self.configuration = configuration
    }

    // MARK: Scene rendering

    /// Renders a scene's objects into an HOA soundfield.
    ///
    /// Object *i* reads channel *i % pcm.channelCount*; a mono source is therefore reused for every
    /// object, which keeps sample-accurate timing identical across objects.
    public func render(
        scene: AESceneGraph,
        pcm: AEFloatPCM,
        order: Int? = nil,
        atTick tick: Int64 = 0
    ) throws(AEError) -> AEFloatPCM {
        let scene = try scene.validated()
        let order = min(max(order ?? configuration.order, 1), 3)
        let format = pcm.format
        guard format.sampleRate >= 8_000, !pcm.channels.isEmpty else {
            throw AEError(code: .invalidArgument, message: "Spatial rendering needs a valid source at ≥ 8 kHz.")
        }
        let frames = pcm.frameCount
        guard frames > 0 else {
            return AEFloatPCM(format: Self.hoaFormat(sampleRate: format.sampleRate, order: order), channels: [])
        }
        let channelCount = (order + 1) * (order + 1)
        var planes = [[Double]](repeating: [Double](repeating: 0, count: frames), count: channelCount)
        let evaluator = AETimelineEvaluator(scene: scene)
        let plan = AEObjectPrioritiser.plan(for: scene, maximumDiscreteObjects: configuration.maximumDiscreteObjects)

        for (index, object) in plan.discreteObjects.enumerated() {
            try accumulate(object: object, index: index, gainScale: 1, pcm: pcm, evaluator: evaluator, tick: tick, order: order, planes: &planes)
        }

        // Folded objects are summed into a separate bed, then scaled once so the bed carries exactly
        // the energy of the objects it replaced. A fixed 1/√n fold gain cannot do that: coherent HOA
        // summation would over-count shared axial components.
        if !plan.foldedObjects.isEmpty {
            var foldedPlanes = [[Double]](repeating: [Double](repeating: 0, count: frames), count: channelCount)
            for (offset, object) in plan.foldedObjects.enumerated() {
                try accumulate(
                    object: object,
                    index: plan.discreteObjects.count + offset,
                    gainScale: 1,
                    pcm: pcm,
                    evaluator: evaluator,
                    tick: tick,
                    order: order,
                    planes: &foldedPlanes
                )
            }
            var bedEnergy = 0.0
            for channel in 0..<channelCount {
                for frame in 0..<frames { bedEnergy += foldedPlanes[channel][frame] * foldedPlanes[channel][frame] }
            }
            var targetEnergy = 0.0
            for (offset, object) in plan.foldedObjects.enumerated() {
                let gain = try gain(for: object, evaluator: evaluator, tick: tick)
                let source = pcm.channels[(plan.discreteObjects.count + offset) % pcm.channels.count]
                var sourceEnergy = 0.0
                for sample in source { sourceEnergy += Double(sample) * Double(sample) }
                targetEnergy += gain * gain * sourceEnergy
            }
            let scale = bedEnergy > 1e-18 ? (targetEnergy / bedEnergy).squareRoot() : 0
            for channel in 0..<channelCount {
                for frame in 0..<frames { planes[channel][frame] += foldedPlanes[channel][frame] * scale }
            }
        }

        return AEFloatPCM(
            format: Self.hoaFormat(sampleRate: format.sampleRate, order: order),
            channels: planes.map { $0.map(Float.init) }
        )
    }

    private func gain(for object: AESpatialObject, evaluator: AETimelineEvaluator, tick: Int64) throws(AEError) -> Double {
        let state = evaluator.state(objectID: object.id, tick: tick)
        let position = state?.position ?? object.position
        let gainDB = (state?.gainDB ?? object.gainDB)
            + configuration.distanceModel.gainDB(atDistance: position.distanceMeters)
        let linear = pow(10, gainDB / 20)
        guard linear.isFinite else {
            throw AEError(code: .invalidArgument, message: "Object \(object.id) produced a non-finite gain.")
        }
        return linear
    }

    private func accumulate(
        object: AESpatialObject,
        index: Int,
        gainScale: Double,
        pcm: AEFloatPCM,
        evaluator: AETimelineEvaluator,
        tick: Int64,
        order: Int,
        planes: inout [[Double]]
    ) throws(AEError) {
        let channelCount = planes.count
        let state = evaluator.state(objectID: object.id, tick: tick)
        let position = state?.position ?? object.position
        let spread = state?.spreadDegrees ?? object.spreadDegrees
        let gain = try gain(for: object, evaluator: evaluator, tick: tick) * gainScale

        var sh = [Double](repeating: 0, count: channelCount)
        ae_hoa_encode(Int32(order), position.azimuthDegrees, position.elevationDegrees, spread, &sh)
        let source = pcm.channels[index % pcm.channels.count]
        for channel in 0..<channelCount {
            let coefficient = sh[channel] * gain
            guard coefficient != 0 else { continue }
            for frame in 0..<min(source.count, planes[channel].count) {
                planes[channel][frame] += Double(source[frame]) * coefficient
            }
        }
    }

    /// Renders a scene and decodes it binaurally with a MagLS filter bank.
    public func renderBinaural(
        scene: AESceneGraph,
        pcm: AEFloatPCM,
        hrtf: AEHRIRSet,
        order: Int? = nil
    ) throws(AEError) -> AEFloatPCM {
        let soundfield = try render(scene: scene, pcm: pcm, order: order)
        let bank = try binauralFilters(for: hrtf, order: order ?? configuration.order)
        return try binauralRender(soundfield: soundfield, bank: bank)
    }

    /// Convolves an HOA soundfield with a binaural filter bank.
    public func binauralRender(soundfield: AEFloatPCM, bank: AEBinauralFilterBank) throws(AEError) -> AEFloatPCM {
        let channels = min(soundfield.channelCount, bank.channelCount)
        guard channels > 0 else {
            throw AEError(code: .invalidArgument, message: "Soundfield has no ambisonic channels.")
        }
        let frames = soundfield.frameCount
        var left = [Double](repeating: 0, count: frames)
        var right = [Double](repeating: 0, count: frames)
        for channel in 0..<channels {
            let input = soundfield.channels[channel]
            for ear in 0..<2 {
                let filter = bank.filter(ear: ear, channel: channel)
                let taps = min(filter.count, frames)
                guard taps > 0 else { continue }
                let base = (ear * bank.channelCount + channel) * bank.taps
                for frame in 0..<frames {
                    var sum = 0.0
                    let limit = min(taps, frame + 1)
                    var tap = 0
                    while tap < limit {
                        sum += Double(input[frame - tap]) * Double(bank.filters[base + tap])
                        tap += 1
                    }
                    if ear == 0 { left[frame] += sum } else { right[frame] += sum }
                }
            }
        }
        let format = AEAudioFormat(sampleRate: soundfield.format.sampleRate, sampleFormat: .float32, channelLayout: .stereo, codec: "LPCM")
        return AEFloatPCM(format: format, channels: [left.map(Float.init), right.map(Float.init)])
    }

    public func binauralFilters(for hrtf: AEHRIRSet, order: Int? = nil) throws(AEError) -> AEBinauralFilterBank {
        let order = min(max(order ?? configuration.order, 1), 3)
        return try AEBinauralBankCompiler().compile(hrtf: hrtf, order: order)
    }

    // MARK: Speaker decoding

    public func decodeAllRAD(
        soundfield: AEFloatPCM,
        speakers: [AESpeaker],
        order: Int? = nil
    ) throws(AEError) -> AEFloatPCM {
        guard !speakers.isEmpty else {
            throw AEError(code: .invalidArgument, message: "AllRAD needs at least one speaker.")
        }
        let order = min(max(order ?? soundfield.format.channelLayout.ambisonicOrder ?? configuration.order, 1), 3)
        let channelCount = (order + 1) * (order + 1)
        guard soundfield.channelCount >= channelCount else {
            throw AEError(code: .invalidArgument, message: "Soundfield has fewer channels than order \(order) requires.")
        }
        let azimuths = speakers.map(\.position.azimuthDegrees)
        let elevations = speakers.map(\.position.elevationDegrees)
        var decoder: OpaquePointer?
        azimuths.withUnsafeBufferPointer { azimuthPointer in
            elevations.withUnsafeBufferPointer { elevationPointer in
                decoder = ae_allrad_decoder_create(
                    Int32(order),
                    azimuthPointer.baseAddress,
                    elevationPointer.baseAddress,
                    Int32(speakers.count)
                )
            }
        }
        guard let decoder else {
            throw AEError(code: .capabilityUnavailable, message: "Unable to create the AllRAD decoder.")
        }
        defer { ae_allrad_decoder_destroy(decoder) }

        let frames = soundfield.frameCount
        var coefficients = [Double](repeating: 0, count: channelCount)
        var feeds = [Double](repeating: 0, count: speakers.count)
        var output = [[Float]](repeating: [Float](repeating: 0, count: frames), count: speakers.count)
        for frame in 0..<frames {
            for channel in 0..<channelCount {
                coefficients[channel] = Double(soundfield.channels[channel][frame])
            }
            coefficients.withUnsafeBufferPointer { pointer in
                feeds.withUnsafeMutableBufferPointer { feedPointer in
                    ae_allrad_decode(decoder, pointer.baseAddress, feedPointer.baseAddress)
                }
            }
            for speaker in 0..<speakers.count {
                output[speaker][frame] = Float(feeds[speaker])
            }
        }
        let format = AEAudioFormat(
            sampleRate: soundfield.format.sampleRate,
            sampleFormat: .float32,
            channelLayout: speakers.count == 2 ? .stereo : .discrete(count: speakers.count),
            codec: "LPCM"
        )
        return AEFloatPCM(format: format, channels: output)
    }

    // MARK: Rotation

    /// Rotates the whole soundfield. Yaw is around up, pitch around right, roll around forward.
    public func rotate(
        soundfield: AEFloatPCM,
        yaw: Double,
        pitch: Double,
        roll: Double,
        order: Int? = nil
    ) throws(AEError) -> AEFloatPCM {
        let order = min(max(order ?? soundfield.format.channelLayout.ambisonicOrder ?? configuration.order, 1), 3)
        let channelCount = (order + 1) * (order + 1)
        guard soundfield.channelCount >= channelCount else {
            throw AEError(code: .invalidArgument, message: "Soundfield has fewer channels than order \(order) requires.")
        }
        guard let rotator = ae_hoa_rotator_create(Int32(order)) else {
            throw AEError(code: .capabilityUnavailable, message: "Unable to create the HOA rotator.")
        }
        defer { ae_hoa_rotator_destroy(rotator) }

        let frames = soundfield.frameCount
        var input = [Double](repeating: 0, count: channelCount)
        var rotated = [Double](repeating: 0, count: channelCount)
        var output = [[Float]](repeating: [Float](repeating: 0, count: frames), count: channelCount)
        for frame in 0..<frames {
            for channel in 0..<channelCount {
                input[channel] = Double(soundfield.channels[channel][frame])
            }
            input.withUnsafeBufferPointer { inputPointer in
                rotated.withUnsafeMutableBufferPointer { rotatedPointer in
                    ae_hoa_rotate(rotator, yaw, pitch, roll, inputPointer.baseAddress, rotatedPointer.baseAddress)
                }
            }
            for channel in 0..<channelCount {
                output[channel][frame] = Float(rotated[channel])
            }
        }
        return AEFloatPCM(
            format: Self.hoaFormat(sampleRate: soundfield.format.sampleRate, order: order),
            channels: output
        )
    }

    // MARK: Stereo up-mix

    public func spatializeStereo(left: [Float], right: [Float], sampleRate: Double) throws(AEError) -> AEStereoUpmixResult {
        try AEStereoUpmixer(configuration: configuration.upmix)
            .render(left: left, right: right, sampleRate: sampleRate, order: configuration.order)
    }

    // MARK: Metadata

    public func summary(for scene: AESceneGraph, hrtf: AEHRIRSet? = nil) -> AESpatialRenderSummary {
        let plan = AEObjectPrioritiser.plan(for: scene, maximumDiscreteObjects: configuration.maximumDiscreteObjects)
        return AESpatialRenderSummary(
            order: configuration.order,
            objectCount: scene.objectCount,
            discreteObjectCount: plan.discreteObjects.count,
            foldedObjectCount: plan.foldedObjects.count,
            provenance: scene.isEstimated ? .estimatedObjects : .nativeStudioObjects,
            usesMeasuredHRTF: hrtf?.provenance.isMeasured ?? false
        )
    }

    // MARK: Helpers

    private static func hoaFormat(sampleRate: Double, order: Int) -> AEAudioFormat {
        AEAudioFormat(sampleRate: sampleRate, sampleFormat: .float32, channelLayout: .ambisonic(order: order), codec: "LPCM")
    }
}
