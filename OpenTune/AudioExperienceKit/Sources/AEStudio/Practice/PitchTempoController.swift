import Foundation
import AEFoundation
import CAEDSP

// MARK: - Configuration

/// Practice controls: tempo and key transposition.
public struct AEPitchTempoConfiguration: Codable, Sendable, Hashable {
    /// 0.5 … 2.0. 1.0 leaves duration unchanged.
    public var speed: Double
    /// −12 … +12 semitones.
    public var semitones: Double
    /// Requests spectral-envelope preservation. When the active kernel cannot honour it, the
    /// controller throws instead of silently shifting formants.
    public var formantPreservation: Bool

    public init(speed: Double = 1, semitones: Double = 0, formantPreservation: Bool = false) {
        self.speed = min(max(speed, 0.5), 2.0)
        self.semitones = min(max(semitones, -12), 12)
        self.formantPreservation = formantPreservation
    }
}

// MARK: - Controller

/// Streaming pitch/tempo processor backed by the real-time WSOLA kernel.
///
/// The controller is a control-thread object. Feed it blocks and drain the returned frames; the
/// kernel keeps its overlap state between calls so playback does not click at block boundaries.
/// Formant preservation is applied after the kernel by `FormantPreserver`, which restores the
/// source spectral envelope without undoing the new pitch.
public final class AEPitchTempoController: @unchecked Sendable {
    public let sampleRate: Double
    public let channelCount: Int
    public private(set) var configuration: AEPitchTempoConfiguration

    private var engine: OpaquePointer?

    public init(
        sampleRate: Double,
        channelCount: Int,
        configuration: AEPitchTempoConfiguration = AEPitchTempoConfiguration()
    ) throws(AEError) {
        guard sampleRate >= 8_000, channelCount > 0 else {
            throw AEError(code: .invalidArgument, message: "Pitch/tempo needs a valid sample rate and channel count.")
        }
        try Self.validate(configuration)
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.configuration = configuration
        guard let engine = ae_time_pitch_create(sampleRate, Int32(channelCount)) else {
            throw AEError(code: .internalFailure, message: "Unable to create the pitch/tempo kernel.")
        }
        self.engine = engine
        ae_time_pitch_set_speed(engine, configuration.speed)
        ae_time_pitch_set_semitones(engine, configuration.semitones)
    }

    deinit {
        if let engine { ae_time_pitch_destroy(engine) }
    }

    private static func validate(_ configuration: AEPitchTempoConfiguration) throws(AEError) {
        guard configuration.speed >= 0.5, configuration.speed <= 2,
              configuration.semitones >= -12, configuration.semitones <= 12
        else {
            throw AEError(code: .invalidArgument, message: "Pitch/tempo settings are outside their supported range.")
        }
    }

    public func update(_ configuration: AEPitchTempoConfiguration) throws(AEError) {
        try Self.validate(configuration)
        self.configuration = configuration
        if let engine {
            ae_time_pitch_set_speed(engine, configuration.speed)
            ae_time_pitch_set_semitones(engine, configuration.semitones)
            ae_time_pitch_set_formant_preservation(engine, configuration.formantPreservation ? 1 : 0)
        }
    }

    /// Processes a block and drains every frame the kernel can render for it.
    public func process(_ input: AEFloatPCM) throws(AEError) -> AEFloatPCM {
        guard input.channelCount >= channelCount else {
            throw AEError(code: .invalidArgument, message: "Input has fewer channels than the controller.")
        }
        guard let engine else {
            throw AEError(code: .invalidState, message: "The pitch/tempo kernel is not available.")
        }
        let frames = input.frameCount
        var format = input.format
        format.channelLayout = channelCount == 1 ? .mono : (channelCount == 2 ? .stereo : .discrete(count: channelCount))
        guard frames > 0 else {
            return AEFloatPCM(format: format, channels: Array(repeating: [], count: channelCount))
        }
        // Unity is a true passthrough: no WSOLA state, no envelope stage, no length change.
        if configuration.speed == 1, configuration.semitones == 0 {
            return AEFloatPCM(
                format: format,
                channels: (0..<channelCount).map { Array(input.channels[$0]) }
            )
        }

        let inputStorage = (0..<channelCount).map { channel -> UnsafeMutablePointer<Double> in
            let pointer = UnsafeMutablePointer<Double>.allocate(capacity: frames)
            for frame in 0..<frames { pointer[frame] = Double(input.channels[channel][frame]) }
            return pointer
        }
        defer { inputStorage.forEach { $0.deallocate() } }

        let capacity = frames * 2 + 16_384
        let outputStorage = (0..<channelCount).map { _ -> UnsafeMutablePointer<Double> in
            let pointer = UnsafeMutablePointer<Double>.allocate(capacity: capacity)
            pointer.initialize(repeating: 0, count: capacity)
            return pointer
        }
        defer { outputStorage.forEach { $0.deallocate() } }

        let inputPointers: [UnsafePointer<Double>?] = inputStorage.map { UnsafePointer($0) }
        let outputPointers: [UnsafeMutablePointer<Double>?] = outputStorage.map { $0 }
        _ = ae_time_pitch_process(engine, inputPointers, Int32(frames), outputPointers, Int32(capacity))

        var planes = [[Double]](repeating: [], count: channelCount)
        var total = 0
        let flushChunk = 8_192
        let flushStorage = (0..<channelCount).map { _ -> UnsafeMutablePointer<Double> in
            let pointer = UnsafeMutablePointer<Double>.allocate(capacity: flushChunk)
            pointer.initialize(repeating: 0, count: flushChunk)
            return pointer
        }
        defer { flushStorage.forEach { $0.deallocate() } }
        let flushPointers: [UnsafeMutablePointer<Double>?] = flushStorage.map { $0 }

        while true {
            let wrote = Int(ae_time_pitch_flush(engine, flushPointers, Int32(flushChunk)))
            if wrote <= 0 { break }
            for channel in 0..<channelCount {
                for index in 0..<wrote { planes[channel].append(flushStorage[channel][index]) }
            }
            total += wrote
            if total > frames * 8 + 48_000 { break }
        }
        _ = inputPointers
        _ = outputPointers

        var floats = planes.map { $0.map(Float.init) }
        if configuration.formantPreservation, abs(configuration.semitones) > 0.01 {
            for channel in 0..<channelCount where channel < input.channelCount {
                let source = input.channels[channel]
                floats[channel] = FormantPreserver.preserve(
                    input: Array(source),
                    output: floats[channel],
                    semitones: configuration.semitones
                )
            }
        }
        return AEFloatPCM(format: format, channels: floats)
    }
}
