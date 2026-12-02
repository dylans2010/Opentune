import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(CoreML)
@preconcurrency import CoreML
#endif

public final class VocalSeparationEngine: @unchecked Sendable {
    public static let shared = VocalSeparationEngine()

    private let modelManager: SingModelManager
    private let stemCache: SingStemCache
    private let lock = NSLock()
    private var memoryPressureObserver: NSObjectProtocol?

    #if canImport(CoreML)
    private var loadedModels: [SingModelID: MLModel] = [:]
    private var runnerOverride: (any SingModelRunner)?
    private var backgroundPrepTask: Task<Void, Never>?
    private var backgroundPrepKey: String?
    #endif

    public init(modelManager: SingModelManager = .shared, stemCache: SingStemCache = .shared) {
        self.modelManager = modelManager
        self.stemCache = stemCache
        self.memoryPressureObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("com.opentune.memoryPressure"),
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.unloadModels()
        }
    }

    deinit {
        if let memoryPressureObserver {
            NotificationCenter.default.removeObserver(memoryPressureObserver)
        }
    }

    public func unloadModels() {
        #if canImport(CoreML)
        lock.withLock {
            backgroundPrepTask?.cancel()
            backgroundPrepTask = nil
            backgroundPrepKey = nil
            loadedModels.removeAll()
        }
        #endif
    }

    public var isSupportedOnThisPlatform: Bool {
        #if canImport(CoreML) && canImport(AVFoundation)
        return true
        #else
        return false
        #endif
    }

    #if canImport(CoreML)
    public func setTestRunner(_ runner: (any SingModelRunner)?) {
        lock.lock()
        defer { lock.unlock() }
        runnerOverride = runner
    }
    #endif

    public func separate(
        sourceURL: URL,
        videoId: String,
        model: SingModelDescriptor,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> SingSeparatedStems {
        #if canImport(CoreML) && canImport(AVFoundation)
        if let cached = await stemCache.stems(for: videoId, sourceURL: sourceURL, modelID: model.id) {
            progress(1)
            return cached
        }
        guard modelManager.isReadyOnDisk(model) else { throw SingError.modelNotReady }
        guard model.downloadable else {
            throw SingError.modelNotConfigured(model.conversionStatus ?? "This model has no verified download yet.")
        }
        let key = Self.preparationKey(videoId: videoId, modelID: model.id)
        // If proactive preparation is already running for this exact track and
        // model, join it instead of cancelling and starting the whole DSP pass
        // again. The cached result appears as soon as that pass commits.
        if let existing = lock.withLock({ backgroundPrepKey == key ? backgroundPrepTask : nil }) {
            await existing.value
            if let cached = await stemCache.stems(for: videoId, sourceURL: sourceURL, modelID: model.id) {
                progress(1)
                return cached
            }
        }
        lock.withLock {
            if backgroundPrepKey != key {
                backgroundPrepTask?.cancel()
                backgroundPrepTask = nil
                backgroundPrepKey = nil
            }
        }
        let separation = Task.detached(priority: .userInitiated) { [self] in
            try await BackgroundWorkCoordinator.shared.run(lane: .vocalSeparation, priority: .userRequested) {
                try Task.checkCancellation()
                return try await self.performSeparation(sourceURL: sourceURL, videoId: videoId, model: model, progress: progress)
            }
        }
        return try await withTaskCancellationHandler {
            try await separation.value
        } onCancel: {
            separation.cancel()
        }
        #else
        throw SingError.unsupportedPlatform
        #endif
    }

    /// Proactively compiles and loads the preferred Sing model if it is already
    /// downloaded, without interrupting active playback.
    public func prepareModelIfReady() async {
        #if canImport(CoreML) && canImport(AVFoundation)
        guard let model = modelManager.preferredReadyModel(), model.downloadable else { return }
        guard await BackgroundWorkCoordinator.shared.shouldAllowHeavyBackgroundAI() else { return }
        _ = try? await BackgroundWorkCoordinator.shared.run(lane: .vocalSeparation, priority: .backgroundRefresh) {
            try Task.checkCancellation()
            _ = try await self.loadRunner(for: model)
        }
        #endif
    }

    /// Proactively separates stems for an eligible local track in the background
    /// via `BackgroundWorkCoordinator` so Sing activates immediately when requested.
    public func prepareTrackInBackground(
        sourceURL: URL,
        videoId: String,
        priority: BackgroundWorkPriority = .upcomingPlayback
    ) async {
        #if canImport(CoreML) && canImport(AVFoundation)
        guard let model = modelManager.preferredReadyModel(), model.downloadable else { return }
        guard FileManager.default.fileExists(atPath: sourceURL.path) else { return }
        if await stemCache.stems(for: videoId, sourceURL: sourceURL, modelID: model.id) != nil { return }
        guard await BackgroundWorkCoordinator.shared.shouldAllowHeavyBackgroundAI() else { return }
        let key = Self.preparationKey(videoId: videoId, modelID: model.id)
        let task = Task.detached(priority: .utility) { [self] in
            _ = try? await BackgroundWorkCoordinator.shared.run(lane: .vocalSeparation, priority: priority) {
                try Task.checkCancellation()
                guard await BackgroundWorkCoordinator.shared.shouldAllowHeavyBackgroundAI() else { return }
                if await self.stemCache.stems(for: videoId, sourceURL: sourceURL, modelID: model.id) != nil { return }
                _ = try? await self.performSeparation(sourceURL: sourceURL, videoId: videoId, model: model) { _ in }
            }
        }
        lock.withLock {
            backgroundPrepTask?.cancel()
            backgroundPrepTask = task
            backgroundPrepKey = key
        }
        defer {
            lock.withLock {
                if backgroundPrepKey == key {
                    backgroundPrepTask = nil
                    backgroundPrepKey = nil
                }
            }
        }
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        #endif
    }

    private static func preparationKey(videoId: String, modelID: SingModelID) -> String {
        videoId + "|" + modelID.rawValue
    }

    #if canImport(CoreML) && canImport(AVFoundation)

    private func performSeparation(
        sourceURL: URL, videoId: String, model: SingModelDescriptor,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> SingSeparatedStems {
        // The DSP accepts exactly the FFT sizes SingFFT supports
        // (power-of-two via radix-2, any other size up to
        // SingFFT.maxSupportedSize via Bluestein) and the bin counts the
        // model contract allows (dim_f <= fftSize / 2 + 1; UVR drops the
        // Nyquist bin, so dim_f = fftSize / 2 there). Anything else is a
        // catalog error and must fail here, loudly, before a single frame
        // is decoded — never silently emit empty spectrograms or silence.
        guard SingFFT.isSupportedSize(model.fftSize),
              model.hopSize > 0, model.segmentSamples >= 2,
              model.framesPerSegment > 0, model.sampleRate > 0,
              model.dimF >= 1, model.dimF <= model.fftSize / 2 + 1 else {
            throw SingError.modelNotConfigured("Invalid model DSP parameters.")
        }
        let runner = try await loadRunner(for: model)
        let file = try openAudioFile(sourceURL)
        let totalFrames = estimatedFrames44k(file)
        let sourceSampleRate = file.processingFormat.sampleRate
        // The reference pipeline normalizes the mix before the STFT (the
        // exported model's fp16 I/O is only safe, and the model only sees
        // its training distribution, for a normalized input). Normalize by
        // the whole-track peak so every segment shares one gain — a
        // per-segment gain would pump at the crossfades — and multiply it
        // back exactly after the iSTFT, so the stems come out at the
        // original level. A silent track normalizes by 1.
        let peak = try peakAmplitude(of: sourceURL, sampleRate: model.sampleRate)
        let gain: Float = peak > 0 ? peak : 1
        let segmentSamples = model.segmentSamples
        let hop = segmentSamples / 2
        guard hop > 0 else {
            throw SingError.modelNotConfigured("Invalid model segment length.")
        }
        let totalSegments = max(1, Int((totalFrames + Int64(hop) - 1) / Int64(hop)))

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("opentune-sing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let vocalsTempURL = tempDir.appendingPathComponent("vocals.wav")
        let instrumentalTempURL = tempDir.appendingPathComponent("instrumental.wav")
        let vocalsWriter = try SingWAVWriter(url: vocalsTempURL, sampleRate: model.sampleRate, channels: 2)
        let instrumentalWriter = try SingWAVWriter(url: instrumentalTempURL, sampleRate: model.sampleRate, channels: 2)

        var windowLeft = [Float]()
        var windowRight = [Float]()
        var pendingVocals: (left: [Float], right: [Float])?
        var pendingInstrumental: (left: [Float], right: [Float])?
        var samplesWritten: Int64 = 0
        var segmentIndex = 0
        var framesReadTotal: Int64 = 0

        let reader = try SingAudioReader(url: sourceURL, targetSampleRate: model.sampleRate, chunkFrames: AVAudioFrameCount(hop))

        while true {
            try Task.checkCancellation()
            while windowLeft.count < segmentSamples {
                guard let chunk = try reader.read() else { break }
                framesReadTotal += Int64(chunk.left.count)
                windowLeft.append(contentsOf: chunk.left)
                windowRight.append(contentsOf: chunk.right)
            }
            let isLast = windowLeft.count < segmentSamples
            guard !windowLeft.isEmpty else { break }
            if windowLeft.count < segmentSamples {
                windowLeft.append(contentsOf: [Float](repeating: 0, count: segmentSamples - windowLeft.count))
                windowRight.append(contentsOf: [Float](repeating: 0, count: segmentSamples - windowRight.count))
            }
            var segmentLeft = Array(windowLeft.prefix(segmentSamples))
            var segmentRight = Array(windowRight.prefix(segmentSamples))
            if gain != 1 {
                let inv = 1 / gain
                for i in 0..<segmentLeft.count {
                    segmentLeft[i] *= inv
                    segmentRight[i] *= inv
                }
            }

            var (vocalsLeft, vocalsRight, instrumentalLeft, instrumentalRight) = try runSegment(
                left: segmentLeft, right: segmentRight, model: model, runner: runner
            )
            if gain != 1 {
                for i in 0..<vocalsLeft.count {
                    vocalsLeft[i] *= gain
                    vocalsRight[i] *= gain
                    instrumentalLeft[i] *= gain
                    instrumentalRight[i] *= gain
                }
            }

            let writeCap = max(0, totalFrames - samplesWritten)
            if let pendingV = pendingVocals, let pendingI = pendingInstrumental {
                let (vL, vR) = crossfade(previous: pendingV, current: (vocalsLeft, vocalsRight), overlap: hop)
                let (iL, iR) = crossfade(previous: pendingI, current: (instrumentalLeft, instrumentalRight), overlap: hop)
                let take = Int(min(Int64(hop), writeCap))
                try writeStereo(writer: vocalsWriter, left: Array(vL.prefix(take)), right: Array(vR.prefix(take)))
                try writeStereo(writer: instrumentalWriter, left: Array(iL.prefix(take)), right: Array(iR.prefix(take)))
                samplesWritten += Int64(take)
            } else {
                let take = Int(min(Int64(hop), writeCap))
                try writeStereo(writer: vocalsWriter, left: Array(vocalsLeft.prefix(take)), right: Array(vocalsRight.prefix(take)))
                try writeStereo(writer: instrumentalWriter, left: Array(instrumentalLeft.prefix(take)), right: Array(instrumentalRight.prefix(take)))
                samplesWritten += Int64(take)
            }
            pendingVocals = (Array(vocalsLeft.suffix(hop)), Array(vocalsRight.suffix(hop)))
            pendingInstrumental = (Array(instrumentalLeft.suffix(hop)), Array(instrumentalRight.suffix(hop)))

            segmentIndex += 1
            progress(min(1, Double(segmentIndex) / Double(totalSegments)))
            windowLeft.removeFirst(min(hop, windowLeft.count))
            windowRight.removeFirst(min(hop, windowRight.count))
            if isLast { break }
        }

        if let pendingV = pendingVocals, let pendingI = pendingInstrumental {
            let remaining = max(0, framesReadTotal - samplesWritten)
            let take = Int(min(Int64(hop), remaining))
            if take > 0 {
                try writeStereo(writer: vocalsWriter, left: Array(pendingV.left.prefix(take)), right: Array(pendingV.right.prefix(take)))
                try writeStereo(writer: instrumentalWriter, left: Array(pendingI.left.prefix(take)), right: Array(pendingI.right.prefix(take)))
                samplesWritten += Int64(take)
            }
        }
        try vocalsWriter.finalize()
        try instrumentalWriter.finalize()
        progress(1)
        // The stems must come back at the source's sample rate: the player
        // only activates stems whose rate matches the original file, so a
        // 48 kHz song separated at the model's 44.1 kHz would otherwise
        // never play. Resample the finished stems back; at 44.1 kHz this
        // is a no-op.
        let finalVocalsURL: URL
        let finalInstrumentalURL: URL
        if sourceSampleRate != model.sampleRate {
            finalVocalsURL = tempDir.appendingPathComponent("vocals-\(Int(sourceSampleRate)).wav")
            finalInstrumentalURL = tempDir.appendingPathComponent("instrumental-\(Int(sourceSampleRate)).wav")
            try resampleWAV(from: vocalsTempURL, to: finalVocalsURL, sampleRate: sourceSampleRate)
            try resampleWAV(from: instrumentalTempURL, to: finalInstrumentalURL, sampleRate: sourceSampleRate)
        } else {
            finalVocalsURL = vocalsTempURL
            finalInstrumentalURL = instrumentalTempURL
        }
        return try await stemCache.store(
            videoId: videoId, sourceURL: sourceURL, modelID: model.id,
            sampleRate: sourceSampleRate, durationSeconds: Double(framesReadTotal) / model.sampleRate,
            vocalsTempURL: finalVocalsURL, instrumentalTempURL: finalInstrumentalURL
        )
    }

    private func openAudioFile(_ url: URL) throws -> AVAudioFile {
        do {
            return try AVAudioFile(forReading: url)
        } catch {
            throw SingError.undecodableFile(error.localizedDescription)
        }
    }

    private func estimatedFrames44k(_ file: AVAudioFile) -> Int64 {
        let rate = file.fileFormat.sampleRate
        guard rate > 0 else { return 0 }
        return Int64(Double(file.length) / rate * 44_100)
    }

    /// Whole-track peak amplitude at the model's sample rate, streaming so
    /// memory stays bounded. One extra decode pass; decode is orders of
    /// magnitude cheaper than inference.
    private func peakAmplitude(of url: URL, sampleRate: Double) throws -> Float {
        let reader = try SingAudioReader(url: url, targetSampleRate: sampleRate, chunkFrames: 65_536)
        var peak: Float = 0
        while let chunk = try reader.read() {
            try Task.checkCancellation()
            for sample in chunk.left {
                let magnitude = sample < 0 ? -sample : sample
                if magnitude > peak { peak = magnitude }
            }
            for sample in chunk.right {
                let magnitude = sample < 0 ? -sample : sample
                if magnitude > peak { peak = magnitude }
            }
        }
        return peak
    }

    /// Resamples a finished stem WAV to another sample rate, streaming.
    private func resampleWAV(from sourceURL: URL, to targetURL: URL, sampleRate: Double) throws {
        let reader = try SingAudioReader(url: sourceURL, targetSampleRate: sampleRate, chunkFrames: 65_536)
        let writer = try SingWAVWriter(url: targetURL, sampleRate: sampleRate, channels: 2)
        while let chunk = try reader.read() {
            try Task.checkCancellation()
            var interleaved = [Float]()
            interleaved.reserveCapacity(chunk.left.count * 2)
            for i in 0..<chunk.left.count {
                interleaved.append(chunk.left[i])
                interleaved.append(chunk.right[i])
            }
            try writer.append(interleaved)
        }
        try writer.finalize()
    }

    /// Decodes an audio file to stereo float32 PCM at a target sample rate,
    /// streaming in chunks. AVAudioFile does not sample-rate-convert — it
    /// reads in the file's own processing format — so anything that is not
    /// already the target format goes through an AVAudioConverter, which
    /// also upmixes mono to stereo and downmixes anything wider. The fast
    /// path keeps the previous direct read when the source already matches
    /// the target, so the common 44.1 kHz stereo download costs nothing
    /// extra. Previously a 48 kHz or mono file was read into a 44.1 kHz
    /// stereo buffer and silently misinterpreted (or the read loop broke
    /// out on a missing second channel and produced empty stems).
    private final class SingAudioReader {
        private let file: AVAudioFile
        private let converter: AVAudioConverter?
        private let inputBuffer: AVAudioPCMBuffer
        private let outputBuffer: AVAudioPCMBuffer
        private var reachedEOF = false
        private var flushedEOF = false

        init(url: URL, targetSampleRate: Double, chunkFrames: AVAudioFrameCount = 8192) throws {
            let file: AVAudioFile
            do {
                file = try AVAudioFile(forReading: url)
            } catch {
                throw SingError.undecodableFile(error.localizedDescription)
            }
            self.file = file
            let sourceFormat = file.processingFormat
            guard let targetFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: targetSampleRate, channels: 2, interleaved: false
            ) else {
                throw SingError.undecodableFile("Could not create the decode format.")
            }
            if sourceFormat.sampleRate == targetSampleRate,
               sourceFormat.channelCount == 2,
               sourceFormat.commonFormat == .pcmFormatFloat32,
               !sourceFormat.isInterleaved {
                self.converter = nil
                guard let buffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: chunkFrames) else {
                    throw SingError.undecodableFile("Could not allocate the decode buffer.")
                }
                self.inputBuffer = buffer
                self.outputBuffer = buffer
            } else {
                guard let converter = AVAudioConverter(from: sourceFormat, to: targetFormat) else {
                    throw SingError.undecodableFile("Could not create the sample-rate converter.")
                }
                self.converter = converter
                // Upsampling can emit more frames than it consumes; size
                // the output buffer for the rate ratio plus filter delay.
                let ratio = max(1, (targetSampleRate / sourceFormat.sampleRate).rounded(.up))
                let outCapacity = AVAudioFrameCount(Double(chunkFrames) * ratio) + 1024
                guard let input = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: chunkFrames),
                      let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else {
                    throw SingError.undecodableFile("Could not allocate the decode buffer.")
                }
                self.inputBuffer = input
                self.outputBuffer = output
            }
        }

        /// Next chunk of decoded audio, or nil at end of file. A converted
        /// chunk may hold fewer frames than requested; the converter keeps
        /// its resampling state across calls, and the tail it still holds
        /// at EOF is at most its filter delay (tens of samples) — negligible
        /// against the zero-padded final segment.
        func read() throws -> (left: [Float], right: [Float])? {
            while true {
                if !reachedEOF {
                    if file.framePosition < file.length {
                        inputBuffer.frameLength = 0
                        let remaining = file.length - file.framePosition
                        let framesToRead = min(inputBuffer.frameCapacity, AVAudioFrameCount(clamping: remaining))
                        if framesToRead > 0 {
                            do {
                                try file.read(into: inputBuffer, frameCount: framesToRead)
                            } catch let error as NSError where error.domain == NSOSStatusErrorDomain && error.code == -39 {
                                // ExtAudioFileRead can return eofErr (-39) at true EOF
                                // when a container's estimated length exceeds decoded frames.
                                if inputBuffer.frameLength == 0 {
                                    reachedEOF = true
                                }
                            } catch {
                                throw SingError.undecodableFile(error.localizedDescription)
                            }
                            if inputBuffer.frameLength == 0 {
                                reachedEOF = true
                            }
                        } else {
                            reachedEOF = true
                        }
                    } else {
                        reachedEOF = true
                    }
                }

                if reachedEOF {
                    guard let converter, !flushedEOF else { return nil }
                    flushedEOF = true
                    outputBuffer.frameLength = 0
                    var conversionError: NSError?
                    let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
                        outStatus.pointee = .endOfStream
                        return nil
                    }
                    if let conversionError {
                        throw SingError.undecodableFile(conversionError.localizedDescription)
                    }
                    if status == .error {
                        throw SingError.undecodableFile("Audio conversion failed.")
                    }
                    let count = Int(outputBuffer.frameLength)
                    guard count > 0 else { return nil }
                    guard let left = outputBuffer.floatChannelData?[0],
                          let right = outputBuffer.floatChannelData?[1] else {
                        throw SingError.undecodableFile("Converted audio has no stereo channels.")
                    }
                    return (
                        Array(UnsafeBufferPointer(start: left, count: count)),
                        Array(UnsafeBufferPointer(start: right, count: count))
                    )
                }

                if let converter {
                    outputBuffer.frameLength = 0
                    var conversionError: NSError?
                    var provided = false
                    let input = inputBuffer
                    let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
                        if provided {
                            outStatus.pointee = .noDataNow
                            return nil
                        }
                        provided = true
                        outStatus.pointee = .haveData
                        return input
                    }
                    if let conversionError {
                        throw SingError.undecodableFile(conversionError.localizedDescription)
                    }
                    if status == .error {
                        throw SingError.undecodableFile("Audio conversion failed.")
                    }
                    let count = Int(outputBuffer.frameLength)
                    guard count > 0 else { continue }
                    guard let left = outputBuffer.floatChannelData?[0],
                          let right = outputBuffer.floatChannelData?[1] else {
                        throw SingError.undecodableFile("Converted audio has no stereo channels.")
                    }
                    return (
                        Array(UnsafeBufferPointer(start: left, count: count)),
                        Array(UnsafeBufferPointer(start: right, count: count))
                    )
                } else {
                    let count = Int(inputBuffer.frameLength)
                    guard let left = inputBuffer.floatChannelData?[0],
                          let right = inputBuffer.floatChannelData?[1] else {
                        throw SingError.undecodableFile("Decoded audio has no stereo channels.")
                    }
                    return (
                        Array(UnsafeBufferPointer(start: left, count: count)),
                        Array(UnsafeBufferPointer(start: right, count: count))
                    )
                }
            }
        }
    }

    private func runSegment(
        left: [Float], right: [Float], model: SingModelDescriptor, runner: any SingModelRunner
    ) throws -> (vocalsLeft: [Float], vocalsRight: [Float], instrumentalLeft: [Float], instrumentalRight: [Float]) {
        try Task.checkCancellation()
        let bins = model.dimF
        let frames = model.framesPerSegment
        let leftSpec = padOrTruncate(try SingDSP.stft(left, fftSize: model.fftSize, hopSize: model.hopSize, frequencyBins: bins), to: frames)
        let rightSpec = padOrTruncate(try SingDSP.stft(right, fftSize: model.fftSize, hopSize: model.hopSize, frequencyBins: bins), to: frames)
        try Task.checkCancellation()
        let (vocalsLeft, vocalsRight, instrumentalLeft, instrumentalRight): (SingSpectrogram, SingSpectrogram, SingSpectrogram, SingSpectrogram) = try autoreleasepool {
            let input = try packInput(left: leftSpec, right: rightSpec, bins: bins, frames: frames, dataType: model.ioDataType)
            let output = try runner.predict(input: input)
            return try unpackOutput(
                output, model: model, mixLeft: leftSpec, mixRight: rightSpec, bins: bins, frames: frames
            )
        }
        try Task.checkCancellation()
        let vL = try SingDSP.istft(vocalsLeft, fftSize: model.fftSize, hopSize: model.hopSize, length: model.segmentSamples)
        let vR = try SingDSP.istft(vocalsRight, fftSize: model.fftSize, hopSize: model.hopSize, length: model.segmentSamples)
        let iL = try SingDSP.istft(instrumentalLeft, fftSize: model.fftSize, hopSize: model.hopSize, length: model.segmentSamples)
        let iR = try SingDSP.istft(instrumentalRight, fftSize: model.fftSize, hopSize: model.hopSize, length: model.segmentSamples)
        return (vL, vR, iL, iR)
    }

    private func padOrTruncate(_ spec: SingSpectrogram, to frames: Int) -> SingSpectrogram {
        if spec.frames == frames { return spec }
        var out = SingSpectrogram(bins: spec.bins, frames: frames)
        let copy = min(spec.frames, frames)
        for frame in 0..<copy {
            for bin in 0..<spec.bins {
                out[bin, frame] = spec[bin, frame]
            }
        }
        return out
    }

    private func packInput(left: SingSpectrogram, right: SingSpectrogram, bins: Int, frames: Int, dataType: SingMultiArrayDataType) throws -> MLMultiArray {
        // The tensor layout is the publisher's contract: [1, 4, dim_f,
        // dim_t], planes [L_re, L_im, R_re, R_im]. Use the array's actual
        // strides rather than assuming packed row-major layout, because
        // Core ML / ANE allocations may pad inner dimensions.
        let input = try MLMultiArray(shape: [1, 4, bins, frames] as [NSNumber], dataType: dataType == .float16 ? .float16 : .float32)
        let strides = input.strides.map(\.intValue)
        guard strides.count == 4, strides.allSatisfy({ $0 >= 0 }) else {
            throw SingError.unexpectedModelOutput("Unexpected input MLMultiArray strides: \(strides).")
        }
        let s1 = strides[1]
        let s2 = strides[2]
        let s3 = strides[3]
        let maxIndex = 3 * s1 + max(0, bins - 1) * s2 + max(0, frames - 1) * s3
        try input.withUnsafeMutableBytes { rawBuffer, _ in
            let elementStride = dataType == .float16 ? MemoryLayout<Float16>.stride : MemoryLayout<Float>.stride
            let availableElements = rawBuffer.count / elementStride
            guard availableElements >= maxIndex + 1, let baseAddress = rawBuffer.baseAddress else {
                throw SingError.unexpectedModelOutput("Input MLMultiArray buffer too small (\(availableElements) < \(maxIndex + 1)).")
            }
            switch dataType {
            case .float16:
                let ptr = baseAddress.assumingMemoryBound(to: Float16.self)
                for frame in 0..<frames {
                    let frameOffset = frame * s3
                    for bin in 0..<bins {
                        let (lr, li) = left[bin, frame]
                        let (rr, ri) = right[bin, frame]
                        let base = bin * s2 + frameOffset
                        ptr[base] = Float16(lr)
                        ptr[s1 + base] = Float16(li)
                        ptr[2 * s1 + base] = Float16(rr)
                        ptr[3 * s1 + base] = Float16(ri)
                    }
                }
            case .float32:
                let ptr = baseAddress.assumingMemoryBound(to: Float.self)
                for frame in 0..<frames {
                    let frameOffset = frame * s3
                    for bin in 0..<bins {
                        let (lr, li) = left[bin, frame]
                        let (rr, ri) = right[bin, frame]
                        let base = bin * s2 + frameOffset
                        ptr[base] = lr
                        ptr[s1 + base] = li
                        ptr[2 * s1 + base] = rr
                        ptr[3 * s1 + base] = ri
                    }
                }
            }
        }
        return input
    }

    private func unpackOutput(
        _ output: MLMultiArray, model: SingModelDescriptor,
        mixLeft: SingSpectrogram, mixRight: SingSpectrogram, bins: Int, frames: Int
    ) throws -> (SingSpectrogram, SingSpectrogram, SingSpectrogram, SingSpectrogram) {
        let shape = output.shape.map { $0.intValue }
        // The output is read in the catalog's dtype. A mismatch (e.g. the
        // artifact actually returns float32 where the catalog says fp16)
        // would silently reinterpret the bytes, so check first, loudly.
        let expectedDataType: MLMultiArrayDataType = model.ioDataType == .float16 ? .float16 : .float32
        guard output.dataType == expectedDataType else {
            throw SingError.unexpectedModelOutput(
                "Model output data type does not match the catalog (\(model.ioDataType))."
            )
        }
        switch model.outputKind {
        case .vocalsOnly:
            guard shape == [1, 4, bins, frames] else {
                throw SingError.unexpectedModelOutput("Expected [1, 4, \(bins), \(frames)], got \(shape).")
            }
        case .allStems:
            guard shape == [1, 16, bins, frames] || shape == [4, 4, bins, frames] else {
                throw SingError.unexpectedModelOutput("Expected [1, 16, \(bins), \(frames)] or [4, 4, \(bins), \(frames)], got \(shape).")
            }
            guard (0..<4).contains(model.vocalsStemIndex) else {
                throw SingError.modelNotConfigured("Invalid vocals stem index \(model.vocalsStemIndex).")
            }
        }
        let strides = output.strides.map(\.intValue)
        guard strides.count == shape.count, strides.count == 4, strides.allSatisfy({ $0 >= 0 }) else {
            throw SingError.unexpectedModelOutput("Unexpected output MLMultiArray strides: \(strides).")
        }
        let s0 = strides[0]
        let s1 = strides[1]
        let s2 = strides[2]
        let s3 = strides[3]
        let maxIndex = zip(shape, strides).reduce(0) { $0 + max(0, $1.0 - 1) * $1.1 }

        func complexSubtract(_ a: SingSpectrogram, _ b: SingSpectrogram) -> SingSpectrogram {
            var out = SingSpectrogram(bins: a.bins, frames: a.frames)
            for frame in 0..<a.frames {
                for bin in 0..<a.bins {
                    let (ar, ai) = a[bin, frame]
                    let (br, bi) = b[bin, frame]
                    out[bin, frame] = (ar - br, ai - bi)
                }
            }
            return out
        }
        func complexAdd(_ spectra: [SingSpectrogram]) -> SingSpectrogram {
            var out = SingSpectrogram(bins: bins, frames: frames)
            for spec in spectra {
                for frame in 0..<frames {
                    for bin in 0..<bins {
                        let (r, i) = spec[bin, frame]
                        let (or, oi) = out[bin, frame]
                        out[bin, frame] = (or + r, oi + i)
                    }
                }
            }
            return out
        }

        return try output.withUnsafeBytes { rawBuffer in
            let elementStride = model.ioDataType == .float16 ? MemoryLayout<Float16>.stride : MemoryLayout<Float>.stride
            let availableElements = rawBuffer.count / elementStride
            guard availableElements >= maxIndex + 1, let baseAddress = rawBuffer.baseAddress else {
                throw SingError.unexpectedModelOutput(
                    "Output MLMultiArray buffer too small (\(availableElements) < \(maxIndex + 1))."
                )
            }

            func stemSpectrogram(batchIndex: Int = 0, channelOffset: Int) -> SingSpectrogram {
                var spec = SingSpectrogram(bins: bins, frames: frames)
                let batchBase = batchIndex * s0
                let realBase = batchBase + channelOffset * s1
                let imagBase = batchBase + (channelOffset + 1) * s1
                switch model.ioDataType {
                case .float16:
                    let ptr = baseAddress.assumingMemoryBound(to: Float16.self)
                    for frame in 0..<frames {
                        let frameOffset = frame * s3
                        for bin in 0..<bins {
                            let offset = bin * s2 + frameOffset
                            spec[bin, frame] = (Float(ptr[realBase + offset]), Float(ptr[imagBase + offset]))
                        }
                    }
                case .float32:
                    let ptr = baseAddress.assumingMemoryBound(to: Float.self)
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

            switch model.outputKind {
            case .vocalsOnly:
                let vL = stemSpectrogram(channelOffset: 0)
                let vR = stemSpectrogram(channelOffset: 2)
                return (vL, vR, complexSubtract(mixLeft, vL), complexSubtract(mixRight, vR))
            case .allStems:
                var stemsL: [SingSpectrogram] = []
                var stemsR: [SingSpectrogram] = []
                if shape[0] == 4 {
                    for s in 0..<4 {
                        stemsL.append(stemSpectrogram(batchIndex: s, channelOffset: 0))
                        stemsR.append(stemSpectrogram(batchIndex: s, channelOffset: 2))
                    }
                } else {
                    for s in 0..<4 {
                        stemsL.append(stemSpectrogram(channelOffset: s * 4))
                        stemsR.append(stemSpectrogram(channelOffset: s * 4 + 2))
                    }
                }
                let vL = stemsL[model.vocalsStemIndex]
                let vR = stemsR[model.vocalsStemIndex]
                let iL = complexAdd(stemsL.enumerated().filter { $0.offset != model.vocalsStemIndex }.map(\.element))
                let iR = complexAdd(stemsR.enumerated().filter { $0.offset != model.vocalsStemIndex }.map(\.element))
                return (vL, vR, iL, iR)
            }
        }
    }

    private func crossfade(
        previous: (left: [Float], right: [Float]),
        current: (left: [Float], right: [Float]),
        overlap: Int
    ) -> (left: [Float], right: [Float]) {
        guard overlap > 0 else { return ([], []) }
        func blend(_ prev: [Float], _ cur: [Float]) -> [Float] {
            let count = min(overlap, min(prev.count, cur.count))
            guard count > 0 else { return [Float](repeating: 0, count: overlap) }
            var out = [Float](repeating: 0, count: overlap)
            for i in 0..<count {
                let t = Float(i) / Float(overlap)
                let angle = t * Float.pi / 2
                let a = cos(angle)
                let b = sin(angle)
                out[i] = prev[i] * a * a + cur[i] * b * b
            }
            return out
        }
        return (
            blend(previous.left, Array(current.left.prefix(overlap))),
            blend(previous.right, Array(current.right.prefix(overlap)))
        )
    }

    private func writeStereo(writer: SingWAVWriter, left: [Float], right: [Float]) throws {
        guard left.count == right.count else {
            throw SingError.unexpectedModelOutput("Stem channel lengths did not match (\(left.count) vs \(right.count)).")
        }
        var interleaved = [Float]()
        interleaved.reserveCapacity(left.count * 2)
        for i in 0..<left.count {
            interleaved.append(left[i])
            interleaved.append(right[i])
        }
        try writer.append(interleaved)
    }

    private func loadRunner(for model: SingModelDescriptor) async throws -> any SingModelRunner {
        if let override = lock.withLock({ runnerOverride }) {
            return override
        }
        guard let packageURL = modelManager.packageURL(for: model.id) else {
            throw SingError.modelNotReady
        }
        let mlModel: MLModel
        if let cached = lock.withLock({ loadedModels[model.id] }) {
            mlModel = cached
        } else {
            let compiledURL = modelManager.compiledModelURL(for: model.id)
            let packageMtime = packageContentsMtime(packageURL)
            let compiledMtime = (try? FileManager.default.attributesOfItem(atPath: compiledURL.path)[.modificationDate] as? Date) ?? .distantPast
            let compiled: URL
            if FileManager.default.fileExists(atPath: compiledURL.path), compiledMtime >= packageMtime {
                compiled = compiledURL
            } else {
                let fresh: URL
                do {
                    fresh = try await MLModel.compileModel(at: packageURL)
                } catch {
                    throw SingError.modelNotConfigured("Could not compile the model package: \(error.localizedDescription)")
                }
                try? FileManager.default.removeItem(at: compiledURL)
                if (try? FileManager.default.moveItem(at: fresh, to: compiledURL)) != nil {
                    compiled = compiledURL
                } else {
                    compiled = fresh
                }
            }
            let config = MLModelConfiguration()
            config.computeUnits = model.computeUnits.mlComputeUnits
            do {
                mlModel = try MLModel(contentsOf: compiled, configuration: config)
            } catch {
                throw SingError.modelNotConfigured("Could not load the compiled model: \(error.localizedDescription)")
            }
            lock.withLock {
                loadedModels[model.id] = mlModel
            }
        }
        return CoreMLModelRunner(model: mlModel, inputFeatureName: model.inputFeatureName, outputFeatureName: model.outputFeatureName)
    }

    private func packageContentsMtime(_ packageURL: URL) -> Date {
        guard let enumerator = FileManager.default.enumerator(
            at: packageURL, includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return .distantPast }
        var newest = Date.distantPast
        for case let url as URL in enumerator {
            if let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               date > newest {
                newest = date
            }
        }
        return newest
    }
    #endif
}

#if canImport(CoreML)
public protocol SingModelRunner: Sendable {
    func predict(input: MLMultiArray) throws -> MLMultiArray
}

public struct CoreMLModelRunner: SingModelRunner, @unchecked Sendable {
    private let model: MLModel
    private let inputFeatureName: String?
    private let outputFeatureName: String?

    public init(model: MLModel, inputFeatureName: String?, outputFeatureName: String?) {
        self.model = model
        self.inputFeatureName = inputFeatureName
        self.outputFeatureName = outputFeatureName
    }

    public func predict(input: MLMultiArray) throws -> MLMultiArray {
        let description = model.modelDescription
        let inputName: String
        if let hint = inputFeatureName, description.inputDescriptionsByName[hint] != nil {
            inputName = hint
        } else {
            let multiArrayInputs = description.inputDescriptionsByName.values.filter { $0.type == .multiArray }
            guard multiArrayInputs.count == 1, let name = multiArrayInputs.first?.name else {
                throw SingError.unexpectedModelOutput(
                    "Could not find the model's input feature (candidates: \(description.inputDescriptionsByName.keys.sorted().joined(separator: ", ")))."
                )
            }
            inputName = name
        }
        let provider = try MLDictionaryFeatureProvider(dictionary: [inputName: MLFeatureValue(multiArray: input)])
        let output = try model.prediction(from: provider)
        let outputName: String
        if let hint = outputFeatureName, output.featureNames.contains(hint) {
            outputName = hint
        } else {
            let multiArrayOutputs = output.featureNames.filter { output.featureValue(for: $0)?.type == .multiArray }
            guard multiArrayOutputs.count == 1, let name = multiArrayOutputs.first else {
                throw SingError.unexpectedModelOutput(
                    "Could not find the model's output feature (candidates: \(output.featureNames.sorted().joined(separator: ", ")))."
                )
            }
            outputName = name
        }
        guard let array = output.featureValue(for: outputName)?.multiArrayValue else {
            throw SingError.unexpectedModelOutput("Output feature \(outputName) is not a multi-array.")
        }
        return array
    }
}
#endif

#if canImport(CoreML)
extension SingComputeUnits {
    var mlComputeUnits: MLComputeUnits {
        switch self {
        case .all: return .all
        case .cpuAndGPU: return .cpuAndGPU
        case .cpuOnly: return .cpuOnly
        }
    }
}
#endif
