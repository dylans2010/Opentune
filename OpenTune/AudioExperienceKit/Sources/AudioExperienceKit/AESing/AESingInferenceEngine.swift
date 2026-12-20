import Foundation
#if canImport(CoreML)
@preconcurrency import CoreML
#endif

/// Genuine neural separation engine: runs the UVR MDX-Net Voc FT Core ML model on STFT
/// windows and reconstructs vocal and instrumental signals in memory via Accelerate/vDSP.
public final class AESingInferenceEngine: @unchecked Sendable {
    public let model: AESingModelDescriptor
    private let lock = NSLock()
    #if canImport(CoreML)
    private var loadedModel: MLModel?
    private var loadedComputeUnits: MLComputeUnits?
    private var reusableInput: MLMultiArray?
    #endif
    private var loadedModelURL: URL?

    public init(model: AESingModelDescriptor = .uvrMDXVocFT) {
        self.model = model
    }

    public var isLoaded: Bool {
        lock.withLock {
            #if canImport(CoreML)
            return loadedModel != nil
            #else
            return false
            #endif
        }
    }

    public var isSupported: Bool {
        #if canImport(CoreML)
        return true
        #else
        return false
        #endif
    }

    public func unload() {
        lock.withLock {
            #if canImport(CoreML)
            loadedModel = nil
            loadedComputeUnits = nil
            reusableInput = nil
            #endif
            loadedModelURL = nil
        }
    }

    #if canImport(CoreML)
    /// Loads or reuses a model. Reuses the loaded session unless the compiled model or compute units change.
    public func loadModel(at compiledURL: URL, computeUnits: MLComputeUnits) throws -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        if loadedModel != nil, loadedModelURL == compiledURL, loadedComputeUnits == computeUnits {
            return 0
        }
        let start = CFAbsoluteTimeGetCurrent()
        let config = MLModelConfiguration()
        config.computeUnits = computeUnits
        let mlModel: MLModel
        do {
            mlModel = try MLModel(contentsOf: compiledURL, configuration: config)
        } catch {
            throw AESingEngineError.modelNotConfigured("Could not load the compiled model: \(error.localizedDescription)")
        }
        let input = try MLMultiArray(
            shape: [1, 4, model.frequencyBins, model.framesPerSegment] as [NSNumber],
            dataType: model.usesFloat16 ? .float16 : .float32
        )
        loadedModel = mlModel
        reusableInput = input
        loadedComputeUnits = computeUnits
        loadedModelURL = compiledURL
        return CFAbsoluteTimeGetCurrent() - start
    }

    private var modelDescriptorBins: Int { model.frequencyBins }
    #endif

    /// Separates one window into vocal and instrumental stereo signals. No disk I/O is performed.
    public func separateSegment(left: [Float], right: [Float]) throws -> (
        vocalLeft: [Float], vocalRight: [Float], instrumentalLeft: [Float], instrumentalRight: [Float]
    ) {
        #if canImport(CoreML)
        guard left.count == model.segmentSamples, right.count == model.segmentSamples else {
            throw AESingEngineError.unexpectedModelOutput(
                "Expected \(model.segmentSamples) samples per channel, got \(left.count) and \(right.count)."
            )
        }
        guard AESingFFT.isSupportedSize(model.fftSize), model.hopSize > 0, model.frequencyBins > 0 else {
            throw AESingEngineError.modelNotConfigured("Invalid model DSP parameters.")
        }
        let bins = model.frequencyBins
        let frames = model.framesPerSegment
        let leftSpec = padOrTruncate(
            try AESingDSP.stft(left, fftSize: model.fftSize, hopSize: model.hopSize, frequencyBins: bins), to: frames
        )
        let rightSpec = padOrTruncate(
            try AESingDSP.stft(right, fftSize: model.fftSize, hopSize: model.hopSize, frequencyBins: bins), to: frames
        )

        lock.lock()
        defer { lock.unlock() }
        guard let mlModel = loadedModel, let input = reusableInput else {
            throw AESingEngineError.modelNotReady
        }
        try fillInput(input, left: leftSpec, right: rightSpec, bins: bins, frames: frames)
        let provider: MLFeatureProvider
        do {
            provider = try MLDictionaryFeatureProvider(dictionary: [
                inputFeatureName(for: mlModel): MLFeatureValue(multiArray: input)
            ])
        } catch {
            throw AESingEngineError.unexpectedModelOutput("Could not build the model input: \(error.localizedDescription)")
        }
        let prediction: MLFeatureProvider
        do {
            prediction = try mlModel.prediction(from: provider)
        } catch {
            throw AESingEngineError.processingFailed("Neural inference failed: \(error.localizedDescription)")
        }
        let outputName = outputFeatureName(for: mlModel, prediction: prediction)
        guard let output = prediction.featureValue(for: outputName)?.multiArrayValue else {
            throw AESingEngineError.unexpectedModelOutput("The model did not return its multi-array output.")
        }
        let (vL, vR, iL, iR) = try unpackOutput(output, mixLeft: leftSpec, mixRight: rightSpec, bins: bins, frames: frames)
        let result = (
            vocalLeft: try AESingDSP.istft(vL, fftSize: model.fftSize, hopSize: model.hopSize, length: model.segmentSamples),
            vocalRight: try AESingDSP.istft(vR, fftSize: model.fftSize, hopSize: model.hopSize, length: model.segmentSamples),
            instrumentalLeft: try AESingDSP.istft(iL, fftSize: model.fftSize, hopSize: model.hopSize, length: model.segmentSamples),
            instrumentalRight: try AESingDSP.istft(iR, fftSize: model.fftSize, hopSize: model.hopSize, length: model.segmentSamples)
        )
        return result
        #else
        throw AESingEngineError.unsupportedPlatform
        #endif
    }

    #if canImport(CoreML)
    private func inputFeatureName(for mlModel: MLModel) -> String {
        let description = mlModel.modelDescription
        if description.inputDescriptionsByName[model.inputFeatureName] != nil {
            return model.inputFeatureName
        }
        let inputs = description.inputDescriptionsByName.values.filter { $0.type == .multiArray }
        if inputs.count == 1, let name = inputs.first?.name { return name }
        return model.inputFeatureName
    }

    private func outputFeatureName(for mlModel: MLModel, prediction: MLFeatureProvider) -> String {
        if prediction.featureNames.contains(model.outputFeatureName) { return model.outputFeatureName }
        let outputs = prediction.featureNames.filter { prediction.featureValue(for: $0)?.type == .multiArray }
        return outputs.first ?? model.outputFeatureName
    }

    private func padOrTruncate(_ spec: AESingSpectrogram, to frames: Int) -> AESingSpectrogram {
        if spec.frames == frames { return spec }
        var out = AESingSpectrogram(bins: spec.bins, frames: frames)
        let copy = min(spec.frames, frames)
        for frame in 0..<copy {
            for bin in 0..<spec.bins {
                out[bin, frame] = spec[bin, frame]
            }
        }
        return out
    }

    /// Fills the reusable preallocated MLMultiArray in place to avoid per-window allocation.
    private func fillInput(_ input: MLMultiArray, left: AESingSpectrogram, right: AESingSpectrogram, bins: Int, frames: Int) throws {
        let strides = input.strides.map(\.intValue)
        guard strides.count == 4, strides.allSatisfy({ $0 >= 0 }) else {
            throw AESingEngineError.unexpectedModelOutput("Unexpected input strides: \(strides).")
        }
        let s1 = strides[1], s2 = strides[2], s3 = strides[3]
        let maxIndex = 3 * s1 + max(0, bins - 1) * s2 + max(0, frames - 1) * s3
        try input.withUnsafeMutableBytes { rawBuffer, _ in
            let elementStride = model.usesFloat16 ? MemoryLayout<Float16>.stride : MemoryLayout<Float>.stride
            let available = rawBuffer.count / elementStride
            guard available >= maxIndex + 1, let base = rawBuffer.baseAddress else {
                throw AESingEngineError.unexpectedModelOutput("Input buffer too small.")
            }
            if model.usesFloat16 {
                let ptr = base.assumingMemoryBound(to: Float16.self)
                for frame in 0..<frames {
                    let frameOffset = frame * s3
                    for bin in 0..<bins {
                        let (lr, li) = left[bin, frame]
                        let (rr, ri) = right[bin, frame]
                        let index = bin * s2 + frameOffset
                        ptr[index] = Float16(lr)
                        ptr[s1 + index] = Float16(li)
                        ptr[2 * s1 + index] = Float16(rr)
                        ptr[3 * s1 + index] = Float16(ri)
                    }
                }
            } else {
                let ptr = base.assumingMemoryBound(to: Float.self)
                for frame in 0..<frames {
                    let frameOffset = frame * s3
                    for bin in 0..<bins {
                        let (lr, li) = left[bin, frame]
                        let (rr, ri) = right[bin, frame]
                        let index = bin * s2 + frameOffset
                        ptr[index] = lr
                        ptr[s1 + index] = li
                        ptr[2 * s1 + index] = rr
                        ptr[3 * s1 + index] = ri
                    }
                }
            }
        }
    }

    private func unpackOutput(
        _ output: MLMultiArray, mixLeft: AESingSpectrogram, mixRight: AESingSpectrogram, bins: Int, frames: Int
    ) throws -> (AESingSpectrogram, AESingSpectrogram, AESingSpectrogram, AESingSpectrogram) {
        let shape = output.shape.map(\.intValue)
        let expected: MLMultiArrayDataType = model.usesFloat16 ? .float16 : .float32
        guard output.dataType == expected, shape == [1, 4, bins, frames] else {
            throw AESingEngineError.unexpectedModelOutput(
                "Expected [1, 4, \(bins), \(frames)] \(expected.rawValue), got \(shape) \(output.dataType.rawValue)."
            )
        }
        let strides = output.strides.map(\.intValue)
        guard strides.count == 4, strides.allSatisfy({ $0 >= 0 }) else {
            throw AESingEngineError.unexpectedModelOutput("Unexpected output strides: \(strides).")
        }
        let s0 = strides[0], s1 = strides[1], s2 = strides[2], s3 = strides[3]
        let maxIndex = zip(shape, [s0, s1, s2, s3]).reduce(0) { $0 + max(0, $1.0 - 1) * $1.1 }

        return try output.withUnsafeBytes { rawBuffer in
            let elementStride = model.usesFloat16 ? MemoryLayout<Float16>.stride : MemoryLayout<Float>.stride
            let available = rawBuffer.count / elementStride
            guard available >= maxIndex + 1, let base = rawBuffer.baseAddress else {
                throw AESingEngineError.unexpectedModelOutput("Output buffer too small.")
            }
            func vocals(channelOffset: Int) -> AESingSpectrogram {
                var spec = AESingSpectrogram(bins: bins, frames: frames)
                let realBase = channelOffset * s1
                let imagBase = (channelOffset + 1) * s1
                if model.usesFloat16 {
                    let ptr = base.assumingMemoryBound(to: Float16.self)
                    for frame in 0..<frames {
                        let frameOffset = frame * s3
                        for bin in 0..<bins {
                            let offset = bin * s2 + frameOffset
                            spec[bin, frame] = (Float(ptr[realBase + offset]), Float(ptr[imagBase + offset]))
                        }
                    }
                } else {
                    let ptr = base.assumingMemoryBound(to: Float.self)
                    for frame in 0..<frames {
                        let frameOffset = frame * s3
                        for bin in 0..<bins {
                            let offset = bin * s2 + frameOffset
                            spec[bin, frame] = (ptr[realBase + offset], ptr[imagBase + offset])
                        }
                    }
                }
                return spec
            }
            func subtract(_ a: AESingSpectrogram, _ b: AESingSpectrogram) -> AESingSpectrogram {
                var out = AESingSpectrogram(bins: bins, frames: frames)
                for frame in 0..<frames {
                    for bin in 0..<bins {
                        let (ar, ai) = a[bin, frame]
                        let (br, bi) = b[bin, frame]
                        out[bin, frame] = (ar - br, ai - bi)
                    }
                }
                return out
            }
            let vL = vocals(channelOffset: 0)
            let vR = vocals(channelOffset: 2)
            return (vL, vR, subtract(mixLeft, vL), subtract(mixRight, vR))
        }
    }
    #endif

    /// Measures actual inference time for one window with the loaded session. Used by diagnostics and tests.
    public func timedSegment(left: [Float], right: [Float]) throws -> (result: (
        vocalLeft: [Float], vocalRight: [Float], instrumentalLeft: [Float], instrumentalRight: [Float]
    ), seconds: TimeInterval) {
        let start = CFAbsoluteTimeGetCurrent()
        let result = try separateSegment(left: left, right: right)
        return (result, CFAbsoluteTimeGetCurrent() - start)
    }
}
