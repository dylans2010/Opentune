import Accelerate
import AVFoundation
import Foundation
import OpenTuneCore

struct CleanMusicRenderedAsset: Sendable, Equatable {
    var url: URL
    var duration: Double
    var frameCount: AVAudioFramePosition
    var methodsUsed: [CleanMusicProcessingMethod]
}

/// Renders the censored copy of a track. The only method is silence: each filtered word is
/// muted for exactly its own span, and every other sample stays untouched.
///
/// The mute is applied with Accelerate (a bulk clear plus two very short ramps per word) and the
/// copy is written as 16-bit PCM, so nothing is re-encoded and a whole library settles quickly.
enum CleanMusicAudioRenderer {
    static let processingVersion = 6
    /// A very short ramp keeps the edge of a muted word free of clicks. It fades only the
    /// edge of that word, never a neighbouring one.
    private static let rampSeconds = 0.008

    static func render(
        sourceURL: URL,
        outputURL: URL,
        segments: [CleanMusicSegment]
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
        let mutePlan = MutePlan(segments: segments, sampleRate: sampleRate)
        var absoluteFrame: AVAudioFramePosition = 0
        var wroteFrames: AVAudioFramePosition = 0

        while absoluteFrame < source.length {
            try Task.checkCancellation()
            let remaining = source.length - absoluteFrame
            let framesToRead = AVAudioFrameCount(min(AVAudioFramePosition(frameCapacity), remaining))
            source.framePosition = absoluteFrame
            try source.read(into: sourceBuffer, frameCount: framesToRead)
            guard sourceBuffer.frameLength > 0 else { break }

            mutePlan.apply(to: sourceBuffer, startFrame: absoluteFrame)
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

    /// The mute windows of one track, in samples. Every window is a clear plus a short fade at
    /// each edge, so a filtered word never touches its neighbours.
    private struct MutePlan {
        struct Window {
            var silenceStart: Int
            var silenceEnd: Int
            var fadeOutStart: Int
            var fadeInEnd: Int
        }

        private let windows: [Window]
        private let rampFrames: Int
        private let downRamp: [Float]
        private let upRamp: [Float]

        init(segments: [CleanMusicSegment], sampleRate: Double) {
            let ramp = max(4, Int((sampleRate * rampSeconds).rounded()))
            rampFrames = ramp
            var merged: [Window] = []
            for segment in segments.sorted(by: { $0.paddedStart < $1.paddedStart }) {
                let start = segment.paddedStart
                let end = max(segment.paddedStart + 0.01, segment.paddedEnd)
                let silentStart = Int((start * sampleRate).rounded())
                let silentEnd = max(silentStart + 1, Int((end * sampleRate).rounded()))
                let window = Window(
                    silenceStart: silentStart,
                    silenceEnd: silentEnd,
                    fadeOutStart: max(0, silentStart - ramp),
                    fadeInEnd: silentEnd + ramp
                )
                // Overlapping windows become one mute: two words back to back get a single
                // fade pair, so a shared ramp is never applied twice to the same samples.
                if var last = merged.last, window.fadeOutStart <= last.fadeInEnd {
                    last.silenceStart = min(last.silenceStart, window.silenceStart)
                    last.silenceEnd = max(last.silenceEnd, window.silenceEnd)
                    last.fadeOutStart = min(last.fadeOutStart, window.fadeOutStart)
                    last.fadeInEnd = max(last.fadeInEnd, window.fadeInEnd)
                    merged[merged.count - 1] = last
                } else {
                    merged.append(window)
                }
            }
            windows = merged
            var down = [Float](repeating: 0, count: ramp)
            var up = [Float](repeating: 0, count: ramp)
            for index in 0..<ramp {
                let progress = Float(index) / Float(ramp)
                down[index] = 1 - progress
                up[index] = progress
            }
            downRamp = down
            upRamp = up
        }

        func apply(to buffer: AVAudioPCMBuffer, startFrame: AVAudioFramePosition) {
            let frames = Int(buffer.frameLength)
            let channels = Int(buffer.format.channelCount)
            guard frames > 0, channels > 0, !windows.isEmpty else { return }
            let bufferStart = Int(startFrame)
            let bufferEnd = bufferStart + frames
            let firstIndex = firstWindowIndex(atOrBefore: bufferStart)
            guard firstIndex < windows.count else { return }

            if buffer.format.isInterleaved {
                guard let base = buffer.audioBufferList.pointee.mBuffers.mData?.assumingMemoryBound(to: Float.self) else { return }
                for index in firstIndex..<windows.count {
                    let window = windows[index]
                    guard window.fadeOutStart < bufferEnd else { break }
                    guard window.fadeInEnd > bufferStart else { continue }
                    let silentFirst = max(0, window.silenceStart - bufferStart)
                    let silentLast = min(frames, window.silenceEnd - bufferStart)
                    if silentLast > silentFirst {
                        vDSP_vclr(base + silentFirst * channels, 1, vDSP_Length((silentLast - silentFirst) * channels))
                    }
                    let downFirst = max(0, window.fadeOutStart - bufferStart)
                    let downLast = min(frames, window.silenceStart - bufferStart)
                    if downLast > downFirst {
                        let count = downLast - downFirst
                        let rampIndex = downFirst + bufferStart - window.fadeOutStart
                        if rampIndex >= 0, rampIndex + count <= rampFrames {
                            downRamp.withUnsafeBufferPointer { ramp in
                                let pointer = ramp.baseAddress! + rampIndex
                                for channel in 0..<channels {
                                    let target = base + downFirst * channels + channel
                                    vDSP_vmul(target, channels, pointer, 1, target, channels, vDSP_Length(count))
                                }
                            }
                        }
                    }
                    let upFirst = max(0, window.silenceEnd - bufferStart)
                    let upLast = min(frames, window.fadeInEnd - bufferStart)
                    if upLast > upFirst {
                        let count = upLast - upFirst
                        let rampIndex = upFirst + bufferStart - window.silenceEnd
                        if rampIndex >= 0, rampIndex + count <= rampFrames {
                            upRamp.withUnsafeBufferPointer { ramp in
                                let pointer = ramp.baseAddress! + rampIndex
                                for channel in 0..<channels {
                                    let target = base + upFirst * channels + channel
                                    vDSP_vmul(target, channels, pointer, 1, target, channels, vDSP_Length(count))
                                }
                            }
                        }
                    }
                }
            } else {
                guard let data = buffer.floatChannelData else { return }
                for index in firstIndex..<windows.count {
                    let window = windows[index]
                    guard window.fadeOutStart < bufferEnd else { break }
                    guard window.fadeInEnd > bufferStart else { continue }
                    let silentFirst = max(0, window.silenceStart - bufferStart)
                    let silentLast = min(frames, window.silenceEnd - bufferStart)
                    if silentLast > silentFirst {
                        for channel in 0..<channels {
                            vDSP_vclr(data[channel] + silentFirst, 1, vDSP_Length(silentLast - silentFirst))
                        }
                    }
                    let downFirst = max(0, window.fadeOutStart - bufferStart)
                    let downLast = min(frames, window.silenceStart - bufferStart)
                    if downLast > downFirst {
                        let count = downLast - downFirst
                        let rampIndex = downFirst + bufferStart - window.fadeOutStart
                        if rampIndex >= 0, rampIndex + count <= rampFrames {
                            for channel in 0..<channels {
                                let pointer = data[channel] + downFirst
                                downRamp.withUnsafeBufferPointer { ramp in
                                    vDSP_vmul(pointer, 1, ramp.baseAddress! + rampIndex, 1, pointer, 1, vDSP_Length(count))
                                }
                            }
                        }
                    }
                    let upFirst = max(0, window.silenceEnd - bufferStart)
                    let upLast = min(frames, window.fadeInEnd - bufferStart)
                    if upLast > upFirst {
                        let count = upLast - upFirst
                        let rampIndex = upFirst + bufferStart - window.silenceEnd
                        if rampIndex >= 0, rampIndex + count <= rampFrames {
                            for channel in 0..<channels {
                                let pointer = data[channel] + upFirst
                                upRamp.withUnsafeBufferPointer { ramp in
                                    vDSP_vmul(pointer, 1, ramp.baseAddress! + rampIndex, 1, pointer, 1, vDSP_Length(count))
                                }
                            }
                        }
                    }
                }
            }
        }

        /// Index of the first window whose fade can still reach this buffer.
        private func firstWindowIndex(atOrBefore frame: Int) -> Int {
            var low = 0
            var high = windows.count
            while low < high {
                let middle = (low + high) / 2
                if windows[middle].fadeInEnd <= frame {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            return low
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
        allowRender: Bool = true
    ) async throws -> CleanMusicRenderedAsset {
        if let cached = await cache.processedAsset(for: analysis, sourceURL: sourceURL, configuration: configuration) {
            return cached
        }
        guard allowRender else { throw CleanMusicError.processingDeferred }
        let outputURL = await cache.outputURL(for: analysis, configuration: configuration)
        let temporaryURL = outputURL.deletingLastPathComponent().appendingPathComponent(".rendering-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        let temporaryRender = try await Task.detached(priority: .userInitiated) {
            try CleanMusicAudioRenderer.render(
                sourceURL: sourceURL,
                outputURL: temporaryURL,
                segments: analysis.segments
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
