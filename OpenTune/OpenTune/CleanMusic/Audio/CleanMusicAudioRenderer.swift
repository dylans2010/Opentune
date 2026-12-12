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
    static let processingVersion = 2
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
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: Int(format.channelCount),
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: !format.isInterleaved,
            AVLinearPCMIsBigEndianKey: false,
        ]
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

            output.framePosition = wroteFrames
            try output.write(from: sourceBuffer)
            wroteFrames += AVAudioFramePosition(sourceBuffer.frameLength)
            absoluteFrame += AVAudioFramePosition(sourceBuffer.frameLength)
        }

        guard wroteFrames > 0 else { throw CleanMusicError.audioRenderFailed }
        let methods: [CleanMusicProcessingMethod]
        if useVocalSuppression {
            methods = [.vocalRemoval]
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
        for frame in 0..<frames {
            let absolute = startFrame + AVAudioFramePosition(frame)
            let time = Double(absolute) / sampleRate
            let envelope = censorshipEnvelope(at: time, segments: segments)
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
        for frame in 0..<frames {
            let absolute = startFrame + AVAudioFramePosition(frame)
            let time = Double(absolute) / sampleRate
            let envelope = censorshipEnvelope(at: time, segments: segments)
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

    private static func censorshipEnvelope(at time: Double, segments: [CleanMusicSegment]) -> Float {
        var gain: Double = 1
        for segment in segments {
            let start = segment.paddedStart
            let end = max(segment.paddedStart + 0.01, segment.paddedEnd)
            let fadeOutStart = max(0, start - rampSeconds)
            let fadeInEnd = end + rampSeconds
            if time < fadeOutStart || time > fadeInEnd { continue }
            let segmentGain: Double
            if time < start {
                segmentGain = 1 - min(1, (time - fadeOutStart) / max(0.0001, start - fadeOutStart))
            } else if time <= end {
                segmentGain = 0
            } else {
                segmentGain = min(1, (time - end) / rampSeconds)
            }
            gain = min(gain, segmentGain)
        }
        return Float(max(0, min(1, gain)))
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
        let rendered = try await Task.detached(priority: .userInitiated) {
            try CleanMusicAudioRenderer.render(
                sourceURL: sourceURL,
                outputURL: outputURL,
                segments: analysis.segments,
                preferredMethod: configuration.censorshipMethod,
                stems: stems
            )
        }.value
        await cache.registerProcessedAsset(rendered, analysis: analysis, sourceURL: sourceURL, configuration: configuration)
        return rendered
    }
}
