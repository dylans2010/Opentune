import AVFoundation
import Foundation
import OpenTuneCore

struct CleanMusicRenderedAsset: Sendable, Equatable {
    var url: URL
    var duration: Double
    var frameCount: AVAudioFramePosition
    var methodsUsed: [CleanMusicProcessingMethod]
}

enum CleanMusicAudioRenderer {
    static let processingVersion = 4
    private static let rampSeconds = 0.018
    private static let beepFrequency = 1000.0
    private static let beepLevel: Float = 0.16

    static func render(
        sourceURL: URL,
        outputURL: URL,
        segments: [CleanMusicSegment],
        preferredMethod: CleanMusicProcessingMethod,
        stems: SingSeparatedStems?
    ) throws -> CleanMusicRenderedAsset {
        guard !segments.isEmpty else { throw CleanMusicError.audioRenderFailed }
        let source = try AVAudioFile(forReading: sourceURL)
        guard source.length > 0, source.processingFormat.sampleRate > 0 else { throw CleanMusicError.audioDecodeFailed }
        let format = source.processingFormat
        guard format.commonFormat == .pcmFormatFloat32 else { throw CleanMusicError.unsupportedAudioSource }

        var vocalsFile: AVAudioFile?
        var instrumentalFile: AVAudioFile?
        if let stems,
           preferredMethod == .vocalRemoval || preferredMethod == .adaptive,
           let vocals = try? AVAudioFile(forReading: stems.vocalsURL),
           let instrumental = try? AVAudioFile(forReading: stems.instrumentalURL),
           vocals.processingFormat.sampleRate == format.sampleRate,
           instrumental.processingFormat.sampleRate == format.sampleRate,
           vocals.processingFormat.channelCount == format.channelCount,
           instrumental.processingFormat.channelCount == format.channelCount,
           abs(vocals.length - source.length) <= AVAudioFramePosition(format.sampleRate / 2),
           abs(instrumental.length - source.length) <= AVAudioFramePosition(format.sampleRate / 2) {
            vocalsFile = vocals
            instrumentalFile = instrumental
        }

        let useVocalSuppression = preferredMethod == .vocalRemoval
            || (preferredMethod == .adaptive && vocalsFile != nil)
        if preferredMethod == .vocalRemoval && vocalsFile == nil {
            throw CleanMusicError.unsupportedAudioSource
        }

        try? FileManager.default.removeItem(at: outputURL)
        try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let sourceFormatID = (source.fileFormat.settings[AVFormatIDKey] as? NSNumber)?.uint32Value
        let losslessSource = sourceFormatID == kAudioFormatLinearPCM || sourceFormatID == kAudioFormatAppleLossless
        let useAAC = !losslessSource && format.channelCount <= 2 && format.sampleRate <= 48_000
        var settings: [String: Any] = [
            AVFormatIDKey: useAAC ? kAudioFormatMPEG4AAC : kAudioFormatAppleLossless,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: Int(format.channelCount),
        ]
        if useAAC { settings[AVEncoderBitRateKey] = 256_000 }
        let output = try AVAudioFile(forWriting: outputURL, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: format.isInterleaved)
        let frameCapacity: AVAudioFrameCount = 65_536
        guard let sourceBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCapacity),
              let vocalBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCapacity),
              let instrumentalBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCapacity) else {
            throw CleanMusicError.audioRenderFailed
        }

        let sampleRate = format.sampleRate
        let sorted = segments.sorted { $0.startTime < $1.startTime }
        var absoluteFrame: AVAudioFramePosition = 0
        var wroteFrames: AVAudioFramePosition = 0
        var usedVocalChunks = false
        var usedFallbackChunks = false

        while absoluteFrame < source.length {
            try Task.checkCancellation()
            let remaining = source.length - absoluteFrame
            let framesToRead = AVAudioFrameCount(min(AVAudioFramePosition(frameCapacity), remaining))
            source.framePosition = absoluteFrame
            try source.read(into: sourceBuffer, frameCount: framesToRead)
            guard sourceBuffer.frameLength > 0 else { break }

            var haveStems = false
            if useVocalSuppression, let vocalsFile, let instrumentalFile {
                vocalsFile.framePosition = absoluteFrame
                instrumentalFile.framePosition = absoluteFrame
                try? vocalsFile.read(into: vocalBuffer, frameCount: framesToRead)
                try? instrumentalFile.read(into: instrumentalBuffer, frameCount: framesToRead)
                haveStems = vocalBuffer.frameLength == sourceBuffer.frameLength && instrumentalBuffer.frameLength == sourceBuffer.frameLength
                if haveStems { usedVocalChunks = true } else { usedFallbackChunks = true }
            }

            if format.isInterleaved {
                processInterleaved(
                    sourceBuffer,
                    vocalBuffer: haveStems ? vocalBuffer : nil,
                    instrumentalBuffer: haveStems ? instrumentalBuffer : nil,
                    startFrame: absoluteFrame,
                    sampleRate: sampleRate,
                    segments: sorted,
                    preferredMethod: preferredMethod,
                    useVocalSuppression: useVocalSuppression
                )
            } else {
                processNonInterleaved(
                    sourceBuffer,
                    vocalBuffer: haveStems ? vocalBuffer : nil,
                    instrumentalBuffer: haveStems ? instrumentalBuffer : nil,
                    startFrame: absoluteFrame,
                    sampleRate: sampleRate,
                    segments: sorted,
                    preferredMethod: preferredMethod,
                    useVocalSuppression: useVocalSuppression
                )
            }

            // Compressed audio files are append-only; assigning framePosition on an AAC/ALAC
            // output throws a native AVAudioFile exception. Writing already advances sequentially.
            try output.write(from: sourceBuffer)
            wroteFrames += AVAudioFramePosition(sourceBuffer.frameLength)
            absoluteFrame += AVAudioFramePosition(sourceBuffer.frameLength)
        }

        guard wroteFrames > 0 else { throw CleanMusicError.audioRenderFailed }
        let methods: [CleanMusicProcessingMethod]
        if useVocalSuppression {
            if usedVocalChunks, usedFallbackChunks {
                methods = [.vocalRemoval, .silence]
            } else if usedVocalChunks {
                methods = [.vocalRemoval]
            } else {
                methods = [.silence]
            }
        } else if preferredMethod == .beep {
            methods = [.beep]
        } else {
            methods = [.silence]
        }
        return CleanMusicRenderedAsset(
            url: outputURL,
            duration: Double(wroteFrames) / sampleRate,
            frameCount: wroteFrames,
            methodsUsed: methods
        )
    }

    private static func processNonInterleaved(
        _ source: AVAudioPCMBuffer,
        vocalBuffer: AVAudioPCMBuffer?,
        instrumentalBuffer: AVAudioPCMBuffer?,
        startFrame: AVAudioFramePosition,
        sampleRate: Double,
        segments: [CleanMusicSegment],
        preferredMethod: CleanMusicProcessingMethod,
        useVocalSuppression: Bool
    ) {
        guard let sourceChannels = source.floatChannelData else { return }
        let vocalChannels = vocalBuffer?.floatChannelData
        let instrumentalChannels = instrumentalBuffer?.floatChannelData
        let channelCount = Int(source.format.channelCount)
        let frames = Int(source.frameLength)
        let envelopes = censorshipEnvelopes(frameCount: frames, startFrame: startFrame, sampleRate: sampleRate, segments: segments)
        for frame in 0..<frames {
            let absolute = startFrame + AVAudioFramePosition(frame)
            let time = Double(absolute) / sampleRate
            let envelope = envelopes[frame]
            let tone = beepValue(at: time, sampleRate: sampleRate, envelope: envelope, preferredMethod: preferredMethod)
            for channel in 0..<channelCount {
                let index = frame
                let original = sourceChannels[channel][index]
                let value: Float
                if useVocalSuppression, let vocalChannels, let instrumentalChannels {
                    let instrumental = instrumentalChannels[channel][index]
                    let vocal = vocalChannels[channel][index]
                    value = instrumental + vocal * envelope
                } else {
                    value = original * envelope + tone
                }
                sourceChannels[channel][index] = max(-1, min(1, value))
            }
        }
    }

    private static func processInterleaved(
        _ source: AVAudioPCMBuffer,
        vocalBuffer: AVAudioPCMBuffer?,
        instrumentalBuffer: AVAudioPCMBuffer?,
        startFrame: AVAudioFramePosition,
        sampleRate: Double,
        segments: [CleanMusicSegment],
        preferredMethod: CleanMusicProcessingMethod,
        useVocalSuppression: Bool
    ) {
        let channelCount = Int(source.format.channelCount)
        let frames = Int(source.frameLength)
        guard channelCount > 0,
              let sourcePointer = source.audioBufferList.pointee.mBuffers.mData?.assumingMemoryBound(to: Float.self) else { return }
        let vocalPointer = vocalBuffer?.audioBufferList.pointee.mBuffers.mData?.assumingMemoryBound(to: Float.self)
        let instrumentalPointer = instrumentalBuffer?.audioBufferList.pointee.mBuffers.mData?.assumingMemoryBound(to: Float.self)
        let envelopes = censorshipEnvelopes(frameCount: frames, startFrame: startFrame, sampleRate: sampleRate, segments: segments)
        for frame in 0..<frames {
            let absolute = startFrame + AVAudioFramePosition(frame)
            let time = Double(absolute) / sampleRate
            let envelope = envelopes[frame]
            let tone = beepValue(at: time, sampleRate: sampleRate, envelope: envelope, preferredMethod: preferredMethod)
            for channel in 0..<channelCount {
                let index = frame * channelCount + channel
                let original = sourcePointer[index]
                let value: Float
                if useVocalSuppression, let vocalPointer, let instrumentalPointer {
                    value = instrumentalPointer[index] + vocalPointer[index] * envelope
                } else {
                    value = original * envelope + tone
                }
                sourcePointer[index] = max(-1, min(1, value))
            }
        }
    }

    private static func censorshipEnvelopes(
        frameCount: Int,
        startFrame: AVAudioFramePosition,
        sampleRate: Double,
        segments: [CleanMusicSegment]
    ) -> [Float] {
        var envelopes = [Float](repeating: 1, count: frameCount)
        let bufferStart = Double(startFrame) / sampleRate
        let bufferEnd = Double(startFrame + AVAudioFramePosition(frameCount)) / sampleRate
        for segment in segments {
            let start = segment.paddedStart
            let end = max(segment.paddedStart + 0.01, segment.paddedEnd)
            let fadeOutStart = max(0, start - rampSeconds)
            let fadeInEnd = end + rampSeconds
            guard fadeInEnd >= bufferStart, fadeOutStart <= bufferEnd else { continue }
            let firstFrame = max(0, Int(((fadeOutStart - bufferStart) * sampleRate).rounded(.down)))
            let lastFrame = min(frameCount - 1, Int(((fadeInEnd - bufferStart) * sampleRate).rounded(.up)))
            guard firstFrame <= lastFrame else { continue }
            for frame in firstFrame...lastFrame {
                let time = Double(startFrame + AVAudioFramePosition(frame)) / sampleRate
                let segmentGain: Double
                if time < start {
                    segmentGain = 1 - min(1, (time - fadeOutStart) / max(0.0001, start - fadeOutStart))
                } else if time <= end {
                    segmentGain = 0
                } else {
                    segmentGain = min(1, (time - end) / rampSeconds)
                }
                envelopes[frame] = min(envelopes[frame], Float(max(0, min(1, segmentGain))))
            }
        }
        return envelopes
    }

    private static func beepValue(
        at time: Double,
        sampleRate: Double,
        envelope: Float,
        preferredMethod: CleanMusicProcessingMethod
    ) -> Float {
        guard preferredMethod == .beep || preferredMethod == .adaptive else { return 0 }
        guard envelope < 0.35 else { return 0 }
        let toneEnvelope = 1 - Double(envelope) / 0.35
        return Float(sin(2 * Double.pi * beepFrequency * time) * Double(beepLevel) * toneEnvelope)
    }
}

struct CleanMusicAudioProcessor: Sendable {
    var cache: CleanMusicCacheManager

    init(cache: CleanMusicCacheManager) {
        self.cache = cache
    }

    func processedAsset(
        for analysis: CleanMusicAnalysis,
        sourceURL: URL,
        configuration: CleanMusicConfiguration,
        stems: SingSeparatedStems?,
        allowRender: Bool = true
    ) async throws -> CleanMusicRenderedAsset {
        if let cached = await cache.processedAsset(for: analysis, sourceURL: sourceURL, configuration: configuration) {
            return cached
        }
        guard allowRender else { throw CleanMusicError.processingDeferred }
        let outputURL = await cache.outputURL(for: analysis, configuration: configuration)
        let temporaryURL = outputURL.deletingLastPathComponent().appendingPathComponent(".rendering-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        let temporaryRender = try await Task.detached(priority: .userInitiated) {
            try CleanMusicAudioRenderer.render(
                sourceURL: sourceURL,
                outputURL: temporaryURL,
                segments: analysis.segments,
                preferredMethod: configuration.censorshipMethod,
                stems: stems
            )
        }.value
        try? FileManager.default.removeItem(at: outputURL)
        try FileManager.default.moveItem(at: temporaryURL, to: outputURL)
        let rendered = CleanMusicRenderedAsset(
            url: outputURL,
            duration: temporaryRender.duration,
            frameCount: temporaryRender.frameCount,
            methodsUsed: temporaryRender.methodsUsed
        )
        await cache.registerProcessedAsset(rendered, analysis: analysis, sourceURL: sourceURL, configuration: configuration)
        return rendered
    }
}
