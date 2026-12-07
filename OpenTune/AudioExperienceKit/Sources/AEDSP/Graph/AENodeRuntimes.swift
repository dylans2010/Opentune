import AEFoundation
import CAEDSP
import Foundation

// MARK: - Buffer

/// A preallocated planar double buffer. All allocation happens at compile time.
final class AEPlanarBuffer {
    let channelCount: Int
    let capacity: Int
    private let storage: UnsafeMutablePointer<Double>
    let pointers: UnsafeMutablePointer<UnsafeMutablePointer<Double>?>
    private let constStorage: UnsafeMutablePointer<UnsafePointer<Double>?>

    init(channelCount: Int, capacity: Int) {
        let channels = max(1, channelCount)
        let frames = max(1, capacity)
        self.channelCount = channels
        self.capacity = frames
        storage = .allocate(capacity: channels * frames)
        storage.initialize(repeating: 0, count: channels * frames)
        pointers = .allocate(capacity: channels)
        constStorage = .allocate(capacity: channels)
        for channel in 0..<channels {
            let plane = storage + channel * frames
            pointers[channel] = plane
            constStorage[channel] = UnsafePointer(plane)
        }
    }

    deinit {
        pointers.deinitialize(count: channelCount)
        pointers.deallocate()
        constStorage.deinitialize(count: channelCount)
        constStorage.deallocate()
        storage.deinitialize(count: channelCount * capacity)
        storage.deallocate()
    }

    func plane(_ channel: Int) -> UnsafeMutablePointer<Double> { pointers[channel]! }

    var constPointers: UnsafePointer<UnsafePointer<Double>?> { UnsafePointer(constStorage) }

    func clear(frames: Int) {
        let count = max(0, min(frames, capacity))
        guard count > 0 else { return }
        for channel in 0..<channelCount {
            pointers[channel]!.update(repeating: 0, count: count)
        }
    }
}

// MARK: - Edge delay

/// A per-edge integer delay used for plugin-delay compensation.
final class AEEdgeDelayLine {
    let channelCount: Int
    let delayFrames: Int
    private let capacity: Int
    private let storage: UnsafeMutablePointer<Double>
    private let writeIndex: UnsafeMutablePointer<Int>

    init(channelCount: Int, delayFrames: Int, maximumBlockFrames: Int) {
        let channels = max(1, channelCount)
        let delay = max(0, delayFrames)
        self.channelCount = channels
        self.delayFrames = delay
        capacity = max(1, delay + maximumBlockFrames + 1)
        storage = .allocate(capacity: channels * capacity)
        storage.initialize(repeating: 0, count: channels * capacity)
        writeIndex = .allocate(capacity: channels)
        writeIndex.initialize(repeating: 0, count: channels)
    }

    deinit {
        storage.deinitialize(count: channelCount * capacity)
        storage.deallocate()
        writeIndex.deinitialize(count: channelCount)
        writeIndex.deallocate()
    }

    /// Reads `frames` delayed samples and adds them into `destination`. No allocation, no locks.
    func add(
        source: UnsafePointer<UnsafePointer<Double>?>,
        frames: Int,
        destination: AEPlanarBuffer,
        destinationChannelCount: Int,
        gain: Double = 1
    ) {
        let channels = min(channelCount, destinationChannelCount)
        guard channels > 0, frames > 0 else { return }
        if delayFrames == 0 {
            for channel in 0..<channels {
                guard let sourcePlane = source[channel], let destinationPlane = destination.pointers[channel] else { continue }
                if gain == 1 {
                    for frame in 0..<frames { destinationPlane[frame] += sourcePlane[frame] }
                } else {
                    for frame in 0..<frames { destinationPlane[frame] += sourcePlane[frame] * gain }
                }
            }
            return
        }

        for channel in 0..<channels {
            guard let sourcePlane = source[channel], let destinationPlane = destination.pointers[channel] else { continue }
            let base = channel * capacity
            var write = writeIndex[channel]
            var read = write - delayFrames
            if read < 0 { read += capacity }
            for frame in 0..<frames {
                storage[base + write] = sourcePlane[frame]
                destinationPlane[frame] += storage[base + read] * gain
                write += 1
                if write >= capacity { write = 0 }
                read += 1
                if read >= capacity { read = 0 }
            }
            writeIndex[channel] = write
        }
    }
}

// MARK: - Runtime base

/// One executable node. Subclasses allocate in `init` and never allocate while processing.
class AENodeRuntime {
    let node: AENodeDescriptor
    let sampleRate: Double
    let maximumBlockFrames: Int
    /// Runtime bypass. Set from the control thread between quanta; a published snapshot is the
    /// preferred way to change processing while audio is running.
    var isBypassed: Bool

    init(node: AENodeDescriptor, sampleRate: Double, maximumBlockFrames: Int) throws(AEError) {
        self.node = node
        self.sampleRate = sampleRate
        self.maximumBlockFrames = maximumBlockFrames
        self.isBypassed = node.isBypassed
    }

    /// Processes `input` into `output` for exactly `frames` frames. Must not allocate.
    func process(
        input: UnsafePointer<UnsafePointer<Double>?>,
        output: UnsafeMutablePointer<UnsafeMutablePointer<Double>?>,
        frames: Int
    ) {}

    /// True when the kernel needs the graph block size to equal `maximumBlockFrames`.
    var requiresFixedBlock: Bool { false }
}

// MARK: - Pass-through

final class AEPassThroughRuntime: AENodeRuntime {
    override func process(
        input: UnsafePointer<UnsafePointer<Double>?>,
        output: UnsafeMutablePointer<UnsafeMutablePointer<Double>?>,
        frames: Int
    ) {
        for channel in 0..<node.outputChannelCount {
            guard let source = input[channel], let destination = output[channel] else { continue }
            if source != UnsafePointer(destination) {
                destination.update(from: source, count: frames)
            }
        }
    }
}

// MARK: - Gain

final class AEGainRuntime: AENodeRuntime {
    private var targetGain: Double
    private var currentGain: Double
    private let smoothingCoefficient: Double

    override init(node: AENodeDescriptor, sampleRate: Double, maximumBlockFrames: Int) throws(AEError) {
        targetGain = pow(10, min(max(node.gainDB, -96), 24) / 20)
        currentGain = targetGain
        smoothingCoefficient = exp(-1 / (0.02 * max(sampleRate, 8_000)))
        try super.init(node: node, sampleRate: sampleRate, maximumBlockFrames: maximumBlockFrames)
    }

    override func process(
        input: UnsafePointer<UnsafePointer<Double>?>,
        output: UnsafeMutablePointer<UnsafeMutablePointer<Double>?>,
        frames: Int
    ) {
        for channel in 0..<node.inputChannelCount {
            guard let source = input[channel], let destination = output[channel] else { continue }
            var gain = currentGain
            for frame in 0..<frames {
                gain += (targetGain - gain) * smoothingCoefficient
                destination[frame] = source[frame] * gain
            }
            currentGain = gain
        }
    }
}

// MARK: - Biquad

final class AEBiquadRuntime: AENodeRuntime {
    private var cascades: [OpaquePointer?] = []

    override init(node: AENodeDescriptor, sampleRate: Double, maximumBlockFrames: Int) throws(AEError) {
        try super.init(node: node, sampleRate: sampleRate, maximumBlockFrames: maximumBlockFrames)
        let designer = ParametricEQDesigner(sampleRate: sampleRate, bands: node.eqBands)
        let sections = try designer.allSections().map(\.kernelValue)
        guard !sections.isEmpty else { return }
        let maximumStages = Int32(max(32, sections.count))
        for _ in 0..<node.inputChannelCount {
            guard let cascade = ae_biquad_cascade_create(maximumStages) else {
                throw .limit("Unable to allocate a biquad cascade.")
            }
            sections.withUnsafeBufferPointer { buffer in
                _ = ae_biquad_cascade_set_sections(cascade, buffer.baseAddress, Int32(buffer.count))
            }
            cascades.append(cascade)
        }
    }

    deinit {
        for cascade in cascades { ae_biquad_cascade_destroy(cascade) }
    }

    override func process(
        input: UnsafePointer<UnsafePointer<Double>?>,
        output: UnsafeMutablePointer<UnsafeMutablePointer<Double>?>,
        frames: Int
    ) {
        let channels = min(cascades.count, node.inputChannelCount)
        for channel in 0..<channels {
            guard let cascade = cascades[channel],
                  let source = input[channel],
                  let destination = output[channel]
            else { continue }
            ae_biquad_cascade_process(cascade, source, destination, Int32(frames))
        }
    }
}

// MARK: - Limiter

final class AELimiterRuntime: AENodeRuntime {
    private var limiter: OpaquePointer?

    override init(node: AENodeDescriptor, sampleRate: Double, maximumBlockFrames: Int) throws(AEError) {
        try super.init(node: node, sampleRate: sampleRate, maximumBlockFrames: maximumBlockFrames)
        let configuration = node.limiter
        limiter = ae_limiter_create(
            Int32(node.inputChannelCount),
            sampleRate,
            configuration.ceilingDBTP,
            configuration.lookaheadMilliseconds,
            configuration.releaseMilliseconds
        )
        guard limiter != nil else { throw .limit("Unable to allocate the true-peak limiter.") }
    }

    deinit { ae_limiter_destroy(limiter) }

    override func process(
        input: UnsafePointer<UnsafePointer<Double>?>,
        output: UnsafeMutablePointer<UnsafeMutablePointer<Double>?>,
        frames: Int
    ) {
        ae_limiter_process(limiter, input, output, Int32(frames))
    }
}

// MARK: - Compressor

final class AECompressorRuntime: AENodeRuntime {
    private var compressor: OpaquePointer?

    override init(node: AENodeDescriptor, sampleRate: Double, maximumBlockFrames: Int) throws(AEError) {
        try super.init(node: node, sampleRate: sampleRate, maximumBlockFrames: maximumBlockFrames)
        let parameters = node.compressor.sanitized()
        compressor = ae_compressor_create(
            Int32(node.inputChannelCount),
            sampleRate,
            parameters.thresholdDB,
            parameters.ratio,
            parameters.attackMilliseconds,
            parameters.releaseMilliseconds,
            parameters.kneeDB,
            parameters.makeupDB
        )
        guard compressor != nil else { throw .limit("Unable to allocate the compressor.") }
    }

    deinit { ae_compressor_destroy(compressor) }

    override func process(
        input: UnsafePointer<UnsafePointer<Double>?>,
        output: UnsafeMutablePointer<UnsafeMutablePointer<Double>?>,
        frames: Int
    ) {
        ae_compressor_process(compressor, input, output, Int32(frames))
    }
}

// MARK: - Convolver

final class AEConvolverRuntime: AENodeRuntime {
    private var convolvers: [OpaquePointer?] = []
    private let impulseResponse: [Double]

    override init(node: AENodeDescriptor, sampleRate: Double, maximumBlockFrames: Int) throws(AEError) {
        impulseResponse = node.impulseResponse
        try super.init(node: node, sampleRate: sampleRate, maximumBlockFrames: maximumBlockFrames)
        for _ in 0..<node.inputChannelCount {
            let convolver = impulseResponse.withUnsafeBufferPointer { buffer in
                ae_convolver_create(buffer.baseAddress, Int32(buffer.count), Int32(maximumBlockFrames))
            }
            guard let convolver else { throw .limit("Unable to allocate a partitioned convolver.") }
            convolvers.append(convolver)
        }
    }

    deinit {
        for convolver in convolvers { ae_convolver_destroy(convolver) }
    }

    override var requiresFixedBlock: Bool { true }

    override func process(
        input: UnsafePointer<UnsafePointer<Double>?>,
        output: UnsafeMutablePointer<UnsafeMutablePointer<Double>?>,
        frames: Int
    ) {
        guard frames == maximumBlockFrames else { return }
        for channel in 0..<min(convolvers.count, node.inputChannelCount) {
            guard let convolver = convolvers[channel],
                  let source = input[channel],
                  let destination = output[channel]
            else { continue }
            ae_convolver_process(convolver, source, destination, Int32(frames))
        }
    }
}

// MARK: - Crossover

final class AECrossoverRuntime: AENodeRuntime {
    private var crossovers: [OpaquePointer?] = []
    private let bandGains: [Double]
    private let bandBuffer: AEPlanarBuffer

    override init(node: AENodeDescriptor, sampleRate: Double, maximumBlockFrames: Int) throws(AEError) {
        let parameters = node.crossover.sanitized()
        bandGains = parameters.bandGainsDB.map { pow(10, $0 / 20) }
        bandBuffer = AEPlanarBuffer(channelCount: 4, capacity: maximumBlockFrames)
        try super.init(node: node, sampleRate: sampleRate, maximumBlockFrames: maximumBlockFrames)
        for _ in 0..<node.inputChannelCount {
            guard let crossover = ae_lr_crossover_4band_create(
                Int32(parameters.order),
                sampleRate,
                parameters.lowFrequency,
                parameters.midFrequency,
                parameters.highFrequency
            ) else {
                throw .limit("Unable to allocate the 4-band crossover.")
            }
            crossovers.append(crossover)
        }
    }

    deinit {
        for crossover in crossovers { ae_lr_crossover_4band_destroy(crossover) }
    }

    override func process(
        input: UnsafePointer<UnsafePointer<Double>?>,
        output: UnsafeMutablePointer<UnsafeMutablePointer<Double>?>,
        frames: Int
    ) {
        guard let band0 = bandBuffer.pointers[0],
              let band1 = bandBuffer.pointers[1],
              let band2 = bandBuffer.pointers[2],
              let band3 = bandBuffer.pointers[3]
        else { return }

        for channel in 0..<min(crossovers.count, node.inputChannelCount) {
            guard let crossover = crossovers[channel],
                  let source = input[channel],
                  let destination = output[channel]
            else { continue }
            ae_lr_crossover_4band_process(crossover, source, band0, band1, band2, band3, Int32(frames))
            let gain0 = bandGains[0], gain1 = bandGains[1], gain2 = bandGains[2], gain3 = bandGains[3]
            for frame in 0..<frames {
                destination[frame] = band0[frame] * gain0 + band1[frame] * gain1
                    + band2[frame] * gain2 + band3[frame] * gain3
            }
        }
    }
}

// MARK: - Spatializer

/// Encodes the stereo image as two objects into a first-to-third order HOA soundfield and
/// decodes it to the configured speaker layout. This is speaker decoding, not HRTF binaural
/// rendering; the spatial tier owns measured-HRTF rendering.
final class AESpatializerRuntime: AENodeRuntime {
    private var decoder: OpaquePointer?
    private let channels: Int
    private let encodeLeft: UnsafeMutablePointer<Double>
    private let encodeRight: UnsafeMutablePointer<Double>
    private let coefficients: UnsafeMutablePointer<Double>
    private let speakerFeed: UnsafeMutablePointer<Double>
    private let parameters: AESpatialNodeParameters

    override init(node: AENodeDescriptor, sampleRate: Double, maximumBlockFrames: Int) throws(AEError) {
        let parameters = node.spatial.sanitized()
        self.parameters = parameters
        channels = Int(ae_hoa_channel_count(Int32(parameters.order)))
        encodeLeft = .allocate(capacity: channels)
        encodeLeft.initialize(repeating: 0, count: channels)
        encodeRight = .allocate(capacity: channels)
        encodeRight.initialize(repeating: 0, count: channels)
        coefficients = .allocate(capacity: channels)
        coefficients.initialize(repeating: 0, count: channels)
        speakerFeed = .allocate(capacity: 32)
        speakerFeed.initialize(repeating: 0, count: 32)
        try super.init(node: node, sampleRate: sampleRate, maximumBlockFrames: maximumBlockFrames)

        decoder = parameters.speakerAzimuths.withUnsafeBufferPointer { azimuths in
            parameters.speakerElevations.withUnsafeBufferPointer { elevations in
                ae_allrad_decoder_create(
                    Int32(parameters.order),
                    azimuths.baseAddress,
                    elevations.baseAddress,
                    Int32(azimuths.count)
                )
            }
        }
        guard decoder != nil else { throw .limit("Unable to allocate the AllRAD speaker decoder.") }
    }

    deinit {
        ae_allrad_decoder_destroy(decoder)
        encodeLeft.deallocate()
        encodeRight.deallocate()
        coefficients.deallocate()
        speakerFeed.deallocate()
    }

    override func process(
        input: UnsafePointer<UnsafePointer<Double>?>,
        output: UnsafeMutablePointer<UnsafeMutablePointer<Double>?>,
        frames: Int
    ) {
        guard let left = input[0], let right = input[1],
              let leftOut = output[0], let rightOut = output[1]
        else { return }
        guard let decoder else { return }

        let spread = parameters.spreadDegrees
        let center = parameters.azimuthDegrees
        let halfWidth = 30.0
        ae_hoa_encode(Int32(parameters.order), center - halfWidth, parameters.elevationDegrees, spread, encodeLeft)
        ae_hoa_encode(Int32(parameters.order), center + halfWidth, parameters.elevationDegrees, spread, encodeRight)

        for frame in 0..<frames {
            let leftSample = left[frame]
            let rightSample = right[frame]
            for channel in 0..<channels {
                coefficients[channel] = encodeLeft[channel] * leftSample + encodeRight[channel] * rightSample
            }
            ae_allrad_decode(decoder, coefficients, speakerFeed)
            leftOut[frame] = speakerFeed[0]
            rightOut[frame] = speakerFeed[1]
        }
    }
}

// MARK: - Stem mixer

final class AEStemMixerRuntime: AENodeRuntime {
    private let stemGainsLeft: [Double]
    private let stemGainsRight: [Double]

    override init(node: AENodeDescriptor, sampleRate: Double, maximumBlockFrames: Int) throws(AEError) {
        let soloed = node.stems.contains(where: \.isSoloed)
        var left: [Double] = []
        var right: [Double] = []
        for stem in node.stems {
            let audible = (!soloed || stem.isSoloed) && !stem.isMuted
            let gain = audible ? stem.linearGain : 0
            let pan = min(max(stem.pan, -1), 1)
            let angle = (pan + 1) * Double.pi / 4
            left.append(gain * cos(angle))
            right.append(gain * sin(angle))
        }
        stemGainsLeft = left
        stemGainsRight = right
        try super.init(node: node, sampleRate: sampleRate, maximumBlockFrames: maximumBlockFrames)
    }

    override func process(
        input: UnsafePointer<UnsafePointer<Double>?>,
        output: UnsafeMutablePointer<UnsafeMutablePointer<Double>?>,
        frames: Int
    ) {
        guard let leftOut = output[0], let rightOut = output[1] else { return }
        leftOut.update(repeating: 0, count: frames)
        rightOut.update(repeating: 0, count: frames)
        let stems = min(node.stems.count, stemGainsLeft.count)
        guard stems > 0 else { return }
        for stem in 0..<stems {
            guard let stemLeft = input[stem * 2], let stemRight = input[stem * 2 + 1] else { continue }
            let gainLeft = stemGainsLeft[stem]
            let gainRight = stemGainsRight[stem]
            for frame in 0..<frames {
                leftOut[frame] += stemLeft[frame] * gainLeft
                rightOut[frame] += stemRight[frame] * gainRight
            }
        }
    }
}

// MARK: - Dither

final class AEDitherRuntime: AENodeRuntime {
    private let bits: Int
    private let mode: AEDSPConfiguration.DitherMode
    private let rng: UnsafeMutablePointer<UInt64>

    override init(node: AENodeDescriptor, sampleRate: Double, maximumBlockFrames: Int) throws(AEError) {
        bits = min(max(node.ditherBits, 8), 32)
        mode = node.ditherMode
        rng = .allocate(capacity: max(1, node.inputChannelCount))
        rng.initialize(repeating: 0x9E37_79B9_7F4A_7C15, count: max(1, node.inputChannelCount))
        try super.init(node: node, sampleRate: sampleRate, maximumBlockFrames: maximumBlockFrames)
    }

    deinit {
        rng.deinitialize(count: max(1, node.inputChannelCount))
        rng.deallocate()
    }

    override func process(
        input: UnsafePointer<UnsafePointer<Double>?>,
        output: UnsafeMutablePointer<UnsafeMutablePointer<Double>?>,
        frames: Int
    ) {
        for channel in 0..<node.inputChannelCount {
            guard let source = input[channel], let destination = output[channel] else { continue }
            if UnsafePointer(destination) != source {
                destination.update(from: source, count: frames)
            }
            switch mode {
            case .off:
                continue
            case .tpdf:
                ae_dither_tpdf(destination, Int32(frames), Int32(bits), rng + channel)
            case .noiseShaped:
                ae_dither_noise_shaped(destination, Int32(frames), Int32(bits), rng + channel)
            }
        }
    }
}

// MARK: - Delay

final class AEDelayRuntime: AENodeRuntime {
    private let delayFrames: Int
    private let capacity: Int
    private let storage: UnsafeMutablePointer<Double>
    private let writeIndex: UnsafeMutablePointer<Int>

    override init(node: AENodeDescriptor, sampleRate: Double, maximumBlockFrames: Int) throws(AEError) {
        delayFrames = max(0, Int((max(0, node.delayMilliseconds) / 1_000 * sampleRate).rounded()))
        capacity = max(1, delayFrames + maximumBlockFrames + 1)
        storage = .allocate(capacity: max(1, node.inputChannelCount) * capacity)
        storage.initialize(repeating: 0, count: max(1, node.inputChannelCount) * capacity)
        writeIndex = .allocate(capacity: max(1, node.inputChannelCount))
        writeIndex.initialize(repeating: 0, count: max(1, node.inputChannelCount))
        try super.init(node: node, sampleRate: sampleRate, maximumBlockFrames: maximumBlockFrames)
    }

    deinit {
        storage.deinitialize(count: max(1, node.inputChannelCount) * capacity)
        storage.deallocate()
        writeIndex.deinitialize(count: max(1, node.inputChannelCount))
        writeIndex.deallocate()
    }

    override func process(
        input: UnsafePointer<UnsafePointer<Double>?>,
        output: UnsafeMutablePointer<UnsafeMutablePointer<Double>?>,
        frames: Int
    ) {
        for channel in 0..<node.inputChannelCount {
            guard let source = input[channel], let destination = output[channel] else { continue }
            let base = channel * capacity
            var write = writeIndex[channel]
            var read = write - delayFrames
            if read < 0 { read += capacity }
            for frame in 0..<frames {
                storage[base + write] = source[frame]
                destination[frame] = storage[base + read]
                write += 1
                if write >= capacity { write = 0 }
                read += 1
                if read >= capacity { read = 0 }
            }
            writeIndex[channel] = write
        }
    }
}
