import AVFoundation
import Foundation
import OpenTuneCore

struct CleanMusicRenderedAsset: Sendable, Equatable {
    var url: URL
    var duration: Double
    var frameCount: AVAudioFramePosition
    var methodsUsed: [CleanMusicProcessingMethod]
}

/// Renders the censored copy of a track. Each filtered word is silenced for exactly its
/// own span. When separated vocals are available only that vocal reference is subtracted;
/// the music underneath is never part of the subtraction.
enum CleanMusicAudioRenderer {
    static let processingVersion = 7

    static func render(
        sourceURL: URL,
        outputURL: URL,
        segments: [CleanMusicSegment],
        vocalReferenceURL: URL? = nil
    ) throws -> CleanMusicRenderedAsset {
        guard !segments.isEmpty else { throw CleanMusicError.audioRenderFailed }
        let source = try AVAudioFile(forReading: sourceURL)
        guard source.length > 0, source.processingFormat.sampleRate > 0 else { throw CleanMusicError.audioDecodeFailed }
        let format = source.processingFormat
        guard format.commonFormat == .pcmFormatFloat32 else { throw CleanMusicError.unsupportedAudioSource }

        try? FileManager.default.removeItem(at: outputURL)
        try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: Int(format.channelCount),
        ]
        let output = try AVAudioFile(forWriting: outputURL, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: format.isInterleaved)
        let frameCapacity: AVAudioFrameCount = 65_536
        guard let sourceBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCapacity) else {
            throw CleanMusicError.audioRenderFailed
        }

        let sampleRate = format.sampleRate
        let channelCount = Int(format.channelCount)
        let silencePlan = SilencePlan(segments: segments, sampleRate: sampleRate)
        let vocalReference = vocalReferenceURL.flatMap {
            VocalReferenceReader(url: $0, outputSampleRate: sampleRate)
        }
        var absoluteFrame: AVAudioFramePosition = 0
        var wroteFrames: AVAudioFramePosition = 0

        while absoluteFrame < source.length {
            try Task.checkCancellation()
            let remaining = source.length - absoluteFrame
            let framesToRead = AVAudioFrameCount(min(AVAudioFramePosition(frameCapacity), remaining))
            source.framePosition = absoluteFrame
            try source.read(into: sourceBuffer, frameCount: framesToRead)
            guard sourceBuffer.frameLength > 0 else { break }

            let frameCount = Int(sourceBuffer.frameLength)
            let vocalChannels = vocalReference?.channels(
                startFrame: absoluteFrame,
                frameCount: frameCount,
                channelCount: channelCount
            )
            silencePlan.apply(
                to: sourceBuffer,
                startFrame: absoluteFrame,
                sampleRate: sampleRate,
                vocalChannels: vocalChannels
            )
            try output.write(from: sourceBuffer)
            wroteFrames += AVAudioFramePosition(sourceBuffer.frameLength)
            absoluteFrame += AVAudioFramePosition(sourceBuffer.frameLength)
        }

        guard wroteFrames > 0 else { throw CleanMusicError.audioRenderFailed }
        return CleanMusicRenderedAsset(
            url: outputURL,
            duration: Double(wroteFrames) / sampleRate,
            frameCount: wroteFrames,
            methodsUsed: [.silence]
        )
    }

    private final class VocalReferenceReader {
        private let file: AVAudioFile
        private let sampleRateRatio: Double

        init?(url: URL, outputSampleRate: Double) {
            guard let file = try? AVAudioFile(forReading: url),
                  file.length > 0,
                  file.processingFormat.commonFormat == .pcmFormatFloat32,
                  file.processingFormat.sampleRate > 0,
                  outputSampleRate > 0 else { return nil }
            self.file = file
            sampleRateRatio = file.processingFormat.sampleRate / outputSampleRate
        }

        func channels(startFrame: AVAudioFramePosition, frameCount: Int, channelCount: Int) -> [[Float]]? {
            guard frameCount > 0, channelCount > 0 else { return nil }
            let inputChannels = Int(file.processingFormat.channelCount)
            guard inputChannels > 0, file.length > 0 else { return nil }

            let outputEnd = Double(startFrame) + Double(frameCount)
            let inputStartExact = Double(startFrame) * sampleRateRatio
            let inputEndExact = outputEnd * sampleRateRatio
            let readStart = max(0, Int(floor(inputStartExact)) - 1)
            let readEnd = min(Int(file.length), Int(ceil(inputEndExact)) + 2)
            guard readEnd > readStart else { return nil }

            let readCapacity = AVAudioFrameCount(readEnd - readStart)
            guard let inputBuffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: readCapacity) else { return nil }
            file.framePosition = AVAudioFramePosition(readStart)
            do {
                try file.read(into: inputBuffer, frameCount: readCapacity)
            } catch {
                return nil
            }
            let inputFrames = Int(inputBuffer.frameLength)
            guard inputFrames > 0 else { return nil }

            func inputSample(channel: Int, frame: Int) -> Float {
                guard frame >= 0, frame < inputFrames else { return 0 }
                let sourceChannel = min(max(0, channel), inputChannels - 1)
                if inputBuffer.format.isInterleaved {
                    guard let base = inputBuffer.audioBufferList.pointee.mBuffers.mData?.assumingMemoryBound(to: Float.self) else { return 0 }
                    return base[frame * inputChannels + sourceChannel]
                }
                guard let channelData = inputBuffer.floatChannelData else { return 0 }
                return channelData[sourceChannel][frame]
            }

            func interpolatedSample(channel: Int, position: Double) -> Float {
                let lower = max(0, min(inputFrames - 1, Int(floor(position))))
                let upper = max(0, min(inputFrames - 1, lower + 1))
                let fraction = Float(max(0, min(1, position - Double(lower))))
                let first = inputSample(channel: channel, frame: lower)
                let second = inputSample(channel: channel, frame: upper)
                return first + (second - first) * fraction
            }

            var output = [[Float]](repeating: [Float](repeating: 0, count: frameCount), count: channelCount)
            for frame in 0..<frameCount {
                let inputPosition = (Double(startFrame) + Double(frame)) * sampleRateRatio - Double(readStart)
                for channel in 0..<channelCount {
                    let value: Float
                    if channelCount == 1, inputChannels > 1 {
                        let left = interpolatedSample(channel: 0, position: inputPosition)
                        let right = interpolatedSample(channel: 1, position: inputPosition)
                        value = (left + right) * 0.5
                    } else {
                        value = interpolatedSample(channel: channel, position: inputPosition)
                    }
                    output[channel][frame] = value
                }
            }
            return output
        }
    }

    private struct SilencePlan {
        struct Window {
            var startFrame: Int
            var endFrame: Int
        }

        private let windows: [Window]

        init(segments: [CleanMusicSegment], sampleRate: Double) {
            var merged: [Window] = []
            for segment in segments.sorted(by: { $0.paddedStart < $1.paddedStart }) {
                let endTime = max(segment.paddedStart + 0.01, segment.paddedEnd)
                let startFrame = max(0, Int((segment.paddedStart * sampleRate).rounded()))
                let endFrame = max(startFrame + 1, Int((endTime * sampleRate).rounded()))
                if var last = merged.last, startFrame <= last.endFrame {
                    last.endFrame = max(last.endFrame, endFrame)
                    merged[merged.count - 1] = last
                } else {
                    merged.append(Window(startFrame: startFrame, endFrame: endFrame))
                }
            }
            windows = merged
        }

        func apply(
            to buffer: AVAudioPCMBuffer,
            startFrame: AVAudioFramePosition,
            sampleRate: Double,
            vocalChannels: [[Float]]?
        ) {
            let frames = Int(buffer.frameLength)
            let channels = Int(buffer.format.channelCount)
            guard frames > 0, channels > 0, !windows.isEmpty, startFrame >= 0 else { return }
            let bufferStart = Int(startFrame)
            let bufferEnd = bufferStart + frames

            let left: UnsafeMutablePointer<Float>
            let right: UnsafeMutablePointer<Float>?
            let stride: Int
            if buffer.format.isInterleaved {
                guard let base = buffer.audioBufferList.pointee.mBuffers.mData?.assumingMemoryBound(to: Float.self) else { return }
                left = base
                right = channels > 1 ? base + 1 : nil
                stride = channels
            } else {
                guard let channelData = buffer.floatChannelData else { return }
                left = channelData[0]
                right = channels > 1 ? channelData[1] : nil
                stride = 1
            }

            for window in windows {
                guard window.startFrame < bufferEnd else { break }
                guard window.endFrame > bufferStart else { continue }
                applyWindow(
                    window,
                    left: left,
                    right: right,
                    stride: stride,
                    channelCount: min(channels, 2),
                    frameCount: frames,
                    firstFrame: startFrame,
                    sampleRate: sampleRate,
                    vocalChannels: vocalChannels
                )
            }
        }

        private func applyWindow(
            _ window: Window,
            left: UnsafeMutablePointer<Float>,
            right: UnsafeMutablePointer<Float>?,
            stride: Int,
            channelCount: Int,
            frameCount: Int,
            firstFrame: AVAudioFramePosition,
            sampleRate: Double,
            vocalChannels: [[Float]]?
        ) {
            func callSilence(vocalLeft: UnsafePointer<Float>?, vocalRight: UnsafePointer<Float>?) {
                var request = CMForbiddenWordSilenceRequest()
                request.left = left
                request.right = right
                request.channelStride = stride
                request.vocalLeft = vocalLeft
                request.vocalRight = vocalRight
                request.vocalStride = 1
                request.frameCount = frameCount
                request.channelCount = UInt32(channelCount)
                request.sampleRate = sampleRate
                request.firstFrame = UInt64(firstFrame)
                request.startTime = Double(window.startFrame) / sampleRate
                request.endTime = Double(window.endFrame) / sampleRate
                request.usedVocalReference = 0
                _ = silenceForbiddenWord(&request)
            }

            if let vocalChannels, let first = vocalChannels.first {
                first.withUnsafeBufferPointer { leftReference in
                    if right != nil, vocalChannels.count > 1 {
                        vocalChannels[1].withUnsafeBufferPointer { rightReference in
                            callSilence(vocalLeft: leftReference.baseAddress, vocalRight: rightReference.baseAddress)
                        }
                    } else {
                        callSilence(vocalLeft: leftReference.baseAddress, vocalRight: nil)
                    }
                }
            } else {
                callSilence(vocalLeft: nil, vocalRight: nil)
            }
        }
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
        allowRender: Bool = true,
        vocalReferenceURL: URL? = nil
    ) async throws -> CleanMusicRenderedAsset {
        if let cached = await cache.processedAsset(for: analysis, sourceURL: sourceURL, configuration: configuration, vocalReferenceURL: vocalReferenceURL) {
            return cached
        }
        guard allowRender else { throw CleanMusicError.processingDeferred }
        let outputURL = await cache.outputURL(for: analysis, configuration: configuration, vocalReferenceURL: vocalReferenceURL)
        let temporaryURL = outputURL.deletingLastPathComponent().appendingPathComponent(".rendering-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        let temporaryRender = try await Task.detached(priority: .userInitiated) {
            try CleanMusicAudioRenderer.render(
                sourceURL: sourceURL,
                outputURL: temporaryURL,
                segments: analysis.segments,
                vocalReferenceURL: vocalReferenceURL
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
        await cache.registerProcessedAsset(rendered, analysis: analysis, sourceURL: sourceURL, configuration: configuration, vocalReferenceURL: vocalReferenceURL)
        return rendered
    }
}
