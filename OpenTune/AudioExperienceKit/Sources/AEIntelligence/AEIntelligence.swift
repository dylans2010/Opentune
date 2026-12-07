import Foundation
import AEFoundation

// MARK: - Engine

/// Deterministic, local music-information-retrieval engine.
///
/// One analysis is performed per content digest and shared by every consumer. All long work is
/// cancellable; progress is reported through a Sendable callback and an async stream.
public actor AEIntelligenceEngine {

    public struct Configuration: Sendable {
        public var fftSize: Int
        public var hopSize: Int
        public var enableChords: Bool
        public var enableVocalEstimate: Bool
        public var maximumAnalysisSeconds: Double?

        public init(
            fftSize: Int = 2_048,
            hopSize: Int = 512,
            enableChords: Bool = true,
            enableVocalEstimate: Bool = true,
            maximumAnalysisSeconds: Double? = nil
        ) {
            self.fftSize = fftSize
            self.hopSize = hopSize
            self.enableChords = enableChords
            self.enableVocalEstimate = enableVocalEstimate
            self.maximumAnalysisSeconds = maximumAnalysisSeconds
        }
    }

    private let configuration: Configuration
    private let cache: (any AESidecarCache)?
    private var memory: [String: AEMusicalIntelligence] = [:]

    public init(configuration: Configuration = Configuration(), cache: (any AESidecarCache)? = nil) {
        self.configuration = configuration
        self.cache = cache
    }

    // MARK: Public API

    public func cached(digest: String) async -> AEMusicalIntelligence? {
        if let cached = memory[digest] { return cached }
        if let cache, let stored = await cache.loadAnalysis(digest: digest) {
            memory[digest] = stored
            return stored
        }
        return nil
    }

    public func analyze(
        pcm: AEFloatPCM,
        includeStructure: Bool = true,
        includeWaveform: Bool = true,
        includeFingerprint: Bool = true,
        progress: (@Sendable (AEProgressUpdate) -> Void)? = nil
    ) async throws(AEError) -> AEMusicalIntelligence {
        try ensureNotCancelled()
        guard let firstChannel = pcm.channels.first, !firstChannel.isEmpty,
              pcm.channels.count == pcm.format.channelCount
        else {
            throw .invalid("Cannot analyze an empty or inconsistent PCM buffer.")
        }
        guard pcm.format.sampleRate >= 8_000, pcm.format.sampleRate <= Double(AELimits.maximumSampleRate) else {
            throw .unsupported("Unsupported analysis sample rate \(pcm.format.sampleRate).")
        }
        guard pcm.channels.allSatisfy({ $0.count == firstChannel.count }) else {
            throw .invalid("Analysis channels must have identical frame counts.")
        }

        let digest = Self.contentDigest(for: pcm)
        if let cached = await cached(digest: digest) {
            progress?(AEProgressUpdate(phase: .finished, completedUnits: 1, totalUnits: 1, message: "Reused cached analysis."))
            return cached
        }

        let started = Date()
        let sampleRate = pcm.format.sampleRate
        let frameCount = firstChannel.count
        let duration = Double(frameCount) / sampleRate
        let stft = try AESTFT(fftSize: configuration.fftSize, hopSize: configuration.hopSize, sampleRate: sampleRate)
            .unwrap(or: .unsupported("Unable to create an STFT for this sample rate."))

        progress?(AEProgressUpdate(phase: .reading, completedUnits: 0, totalUnits: 1, message: "Computing spectrogram."))
        try ensureNotCancelled()

        var mono = [Float](repeating: 0, count: frameCount)
        let channelGain = 1 / Float(max(1, pcm.channels.count))
        for channel in pcm.channels {
            for index in 0..<frameCount { mono[index] += channel[index] * channelGain }
        }
        let spectrogram = stft.spectrogram(mono)
        guard spectrogram.frameCount > 1 else {
            throw .unsupported("The recording is too short to analyze.")
        }
        progress?(AEProgressUpdate(phase: .reading, completedUnits: 0.2, totalUnits: 1, message: "Spectrogram ready."))

        try ensureNotCancelled()
        progress?(AEProgressUpdate(phase: .analyzing, completedUnits: 0.25, totalUnits: 1, message: "Estimating tuning and chroma."))
        let tuning = TuningEstimator().estimate(samples: mono, sampleRate: sampleRate)
        let chromaExtractor = ChromaExtractor()
        let chromaSequence = chromaExtractor.chromaSequence(spectrogram: spectrogram, tuningCents: tuning ?? 0)

        try ensureNotCancelled()
        progress?(AEProgressUpdate(phase: .analyzing, completedUnits: 0.4, totalUnits: 1, message: "Extracting spectral descriptors."))
        let melFilterbank = AEMelFilterbank(sampleRate: sampleRate, fftSize: configuration.fftSize)
        var spectralAccumulator = AESpectralAccumulator()
        var rmsPerFrame = [Double](repeating: 0, count: spectrogram.frameCount)
        var mfccPerFrame = [[Double]](repeating: [], count: spectrogram.frameCount)
        for frame in 0..<spectrogram.frameCount {
            let previous = frame > 0 ? spectrogram.row(frame - 1) : nil
            let descriptor = AESpectralDescriptors.analyze(spectrogram: spectrogram, frame: frame, previous: previous)
            let mel = melFilterbank.energies(spectrogram: spectrogram, frame: frame)
            let mfcc = AEMelFilterbank.mfcc(from: mel)
            spectralAccumulator.add(frame: descriptor, mfcc: mfcc)
            mfccPerFrame[frame] = mfcc
            rmsPerFrame[frame] = descriptor.rms
        }

        try ensureNotCancelled()
        progress?(AEProgressUpdate(phase: .analyzing, completedUnits: 0.5, totalUnits: 1, message: "Tracking tempo and beats."))
        let envelope = OnsetDetector().envelope(spectrogram: spectrogram)
        let beatResult = BeatTracker().track(envelope: envelope)

        let chromaAverage = chromaExtractor.averageProfile(
            spectrogram: spectrogram,
            from: 0,
            to: spectrogram.frameCount - 1,
            tuningCents: tuning ?? 0
        )
        let key = KeyEstimator().estimate(chroma: chromaExtractor.fold(chromaAverage))
        let chords: [AEChordEstimate]
        if configuration.enableChords {
            chords = ChordEstimator().estimate(chroma: chromaSequence, frameRate: spectrogram.frameRate, tuningCents: tuning ?? 0)
        } else {
            chords = []
        }

        try ensureNotCancelled()
        progress?(AEProgressUpdate(phase: .analyzing, completedUnits: 0.62, totalUnits: 1, message: "Measuring loudness and dynamics."))
        let loudness = LoudnessAnalyzer().analyze(channels: pcm.channels, sampleRate: sampleRate)
        let forensics = ForensicsAnalyzer().analyze(channels: pcm.channels, sampleRate: sampleRate, spectrogram: spectrogram)
        let harmonicPercussive = AESpectralDescriptors.harmonicPercussiveRatio(spectrogram: spectrogram)
        let spectral = spectralAccumulator.summary(harmonicPercussiveRatio: harmonicPercussive)

        var sections: [AESection] = []
        var vocalActivity: AEVocalActivityMap?
        var cuePoints: [AEDJCuePoint] = []

        if includeStructure {
            try ensureNotCancelled()
            progress?(AEProgressUpdate(phase: .analyzing, completedUnits: 0.72, totalUnits: 1, message: "Segmenting structure."))
            let features = structureFeatures(chroma: chromaSequence, mfcc: mfccPerFrame, rms: rmsPerFrame, frameRate: spectrogram.frameRate)
            let windowSeconds = 0.5
            sections = AESSegmenter().segment(
                features: features.vectors,
                frameRate: 1 / windowSeconds,
                energy: features.energy,
                duration: duration
            )
        }

        if configuration.enableVocalEstimate {
            vocalActivity = VocalActivityDetector().detect(spectrogram: spectrogram, duration: duration)
        }

        let beatConfidence = beatResult?.confidence ?? 0
        if let beatResult {
            cuePoints = DJCuePointGenerator().cuePoints(
                beats: beatResult.beats,
                downbeats: beatResult.downbeats,
                sections: sections,
                vocalActivity: vocalActivity,
                duration: duration,
                confidence: beatConfidence
            )
        }

        var waveform: AEWaveformPyramid?
        if includeWaveform {
            try ensureNotCancelled()
            progress?(AEProgressUpdate(phase: .analyzing, completedUnits: 0.82, totalUnits: 1, message: "Building waveform pyramid."))
            waveform = MipmappedRGBWaveformBuilder().build(channels: pcm.channels, sampleRate: sampleRate)
        }

        var fingerprint: AEFingerprint?
        if includeFingerprint {
            try ensureNotCancelled()
            progress?(AEProgressUpdate(phase: .analyzing, completedUnits: 0.9, totalUnits: 1, message: "Fingerprinting."))
            fingerprint = LocalAcousticFingerprinter().fingerprint(channels: pcm.channels, sampleRate: sampleRate)
        }

        let result = AEMusicalIntelligence(
            contentDigest: digest,
            durationSeconds: duration,
            tempo: beatResult.map {
                AETempoEstimate(
                    bpm: $0.bpm,
                    confidence: $0.confidence,
                    beatConfidence: $0.confidence,
                    swingRatio: $0.swingRatio,
                    rhythmicDensity: $0.rhythmicDensity,
                    tempoMap: $0.tempoMap
                )
            },
            beats: beatResult?.beats ?? [],
            downbeats: beatResult?.downbeats ?? [],
            timeSignature: beatResult?.timeSignature,
            key: key,
            tuningCents: tuning,
            chords: chords,
            loudness: loudness,
            spectral: spectral,
            forensics: forensics,
            sections: sections,
            cuePoints: cuePoints,
            vocalActivity: vocalActivity,
            waveform: waveform,
            fingerprint: fingerprint,
            analyzedAt: Date(),
            analysisDurationSeconds: Date().timeIntervalSince(started)
        )

        memory[digest] = result
        if let cache { await cache.storeAnalysis(result, digest: digest) }
        progress?(AEProgressUpdate(phase: .finished, completedUnits: 1, totalUnits: 1, message: "Analysis complete."))
        return result
    }

    /// Progress-only stream for hosts that do not want a callback. Call `analyze` to obtain the result.
    public nonisolated func progressStream(for pcm: AEFloatPCM) -> AsyncThrowingStream<AEProgressUpdate, Error> {
        let engine = self
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    _ = try await engine.analyze(pcm: pcm) { update in
                        continuation.yield(update)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Helpers

    private func ensureNotCancelled() throws(AEError) {
        if Task.isCancelled { throw .cancelled() }
    }

    private func structureFeatures(chroma: [[Double]], mfcc: [[Double]], rms: [Double], frameRate: Double) -> (vectors: [[Double]], energy: [Double]) {
        let hop = max(1, Int(0.5 * frameRate))
        guard !chroma.isEmpty else { return ([], []) }
        var vectors: [[Double]] = []
        var energy: [Double] = []
        var start = 0
        while start < chroma.count {
            let end = min(chroma.count, start + hop)
            var vector = [Double](repeating: 0, count: 12 + 13)
            var energySum = 0.0
            var energySquare = 0.0
            for frame in start..<end {
                let profile = chroma[frame]
                for bin in 0..<min(12, profile.count) { vector[bin] += profile[bin] }
                if frame < mfcc.count {
                    for index in 0..<min(13, mfcc[frame].count) { vector[12 + index] += mfcc[frame][index] * 0.15 }
                }
                let value = rms[min(frame, rms.count - 1)]
                energySum += value
                energySquare += value * value
            }
            let count = Double(end - start)
            vector = vector.map { $0 / count }
            vector.append((energySquare / count).squareRoot() * 5)
            vectors.append(vector)
            energy.append(energySum / count)
            start = end
        }
        return (vectors, energy)
    }

    /// Content identity over the format header and every sample's bit pattern.
    static func contentDigest(for pcm: AEFloatPCM) -> String {
        var writer = AEBinaryWriter()
        writer.writeFloat64(pcm.format.sampleRate)
        writer.writeUInt32(UInt32(pcm.format.channelCount))
        writer.write(pcm.format.sampleFormat.rawValue.data(using: .utf8) ?? Data())
        var hasher = SHA256Streaming()
        let header = [UInt8](writer.data)
        hasher.update(header, count: header.count)
        for channel in pcm.channels {
            var buffer = [UInt8]()
            buffer.reserveCapacity(1 << 16)
            for sample in channel {
                let bits = sample.bitPattern.littleEndian
                buffer.append(UInt8(bits & 0xFF))
                buffer.append(UInt8((bits >> 8) & 0xFF))
                buffer.append(UInt8((bits >> 16) & 0xFF))
                buffer.append(UInt8((bits >> 24) & 0xFF))
                if buffer.count >= (1 << 16) {
                    hasher.update(buffer, count: buffer.count)
                    buffer.removeAll(keepingCapacity: true)
                }
            }
            if !buffer.isEmpty { hasher.update(buffer, count: buffer.count) }
        }
        return AEHex.encode(hasher.finalize())
    }
}

// MARK: - Small helpers

private extension Optional {
    func unwrap(or error: AEError) throws(AEError) -> Wrapped {
        guard let self else { throw error }
        return self
    }
}
