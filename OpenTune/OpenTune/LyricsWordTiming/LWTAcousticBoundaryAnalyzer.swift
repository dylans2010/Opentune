import AVFoundation
import Accelerate
import Foundation
import OpenTuneCore

/// Bounded acoustic refinement for recognizer-produced word boundaries.
///
/// The analyzer never creates timing for unmatched lyric words. It only nudges
/// boundaries that already came from the recognizer, inside a small evidence
/// window, using changes in the recording's short-time energy envelope. When
/// the evidence is weak the original recognizer boundary is kept unchanged.
enum LWTAcousticBoundaryAnalyzer {
    fileprivate static let hopSeconds = 0.010
    private static let maxStartAdjustmentMs: Int64 = 180
    private static let maxEndAdjustmentMs: Int64 = 140

    static func refineRecognizedWords(_ words: [LyricWord], audioURL: URL) async -> [LyricWord] {
        guard words.count > 1 else { return words }
        return await Task.detached(priority: .utility) {
            guard let envelope = try? AcousticEnvelope(url: audioURL) else { return words }
            return refine(words, envelope: envelope)
        }.value
    }

    private static func refine(_ words: [LyricWord], envelope: AcousticEnvelope) -> [LyricWord] {
        var refined: [LyricWord] = []
        refined.reserveCapacity(words.count)

        for (index, word) in words.enumerated() {
            var startMs = word.startMs
            var endMs = word.endMs

            if let acousticStart = envelope.startEvidence(
                nearMs: word.startMs,
                beforeMs: 220,
                afterMs: 130
            ), abs(acousticStart - word.startMs) <= maxStartAdjustmentMs {
                startMs = acousticStart
            }

            if let acousticEnd = envelope.endEvidence(
                nearMs: word.endMs,
                beforeMs: 150,
                afterMs: 220
            ), abs(acousticEnd - word.endMs) <= maxEndAdjustmentMs {
                endMs = acousticEnd
            }

            if index > 0 {
                startMs = max(startMs, refined[index - 1].endMs - 20)
            }
            if index + 1 < words.count {
                endMs = min(endMs, words[index + 1].startMs + 30)
            }
            if endMs - startMs < 50 {
                startMs = word.startMs
                endMs = word.endMs
            }

            refined.append(LyricWord(
                startMs: max(0, startMs),
                endMs: max(1, endMs),
                text: word.text,
                confidence: word.confidence,
                acousticallyMeasured: true
            ))
        }
        return refined
    }
}

private struct AcousticEnvelope {
    let values: [Float]
    let hopSeconds: Double
    let noiseFloor: Float
    let peak: Float

    init(url: URL) throws {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard file.length > 0,
              format.sampleRate > 0,
              format.commonFormat == .pcmFormatFloat32,
              format.channelCount > 0 else {
            throw CocoaError(.coderReadCorrupt)
        }

        hopSeconds = LWTAcousticBoundaryAnalyzer.hopSeconds
        let hopFrames = max(1, Int((format.sampleRate * hopSeconds).rounded()))
        let capacity = AVAudioFrameCount(min(file.length, AVAudioFramePosition(format.sampleRate)))
        guard capacity > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
            throw CocoaError(.coderReadCorrupt)
        }

        var buckets: [Float] = []
        var accum: Float = 0
        var count = 0
        let channels = Int(format.channelCount)

        while file.framePosition < file.length {
            try Task.checkCancellation()
            let remaining = file.length - file.framePosition
            let request = AVAudioFrameCount(min(AVAudioFramePosition(capacity), remaining))
            try file.read(into: buffer, frameCount: request)
            let frames = Int(buffer.frameLength)
            guard frames > 0, let channelData = buffer.floatChannelData else { break }

            var frame = 0
            while frame < frames {
                let length = min(hopFrames - count, frames - frame)
                var meanSquareSum: Float = 0
                for channel in 0..<channels {
                    var meanSquare: Float = 0
                    if format.isInterleaved {
                        vDSP_measqv(channelData[0].advanced(by: frame * channels + channel), vDSP_Stride(channels), &meanSquare, vDSP_Length(length))
                    } else {
                        vDSP_measqv(channelData[channel].advanced(by: frame), 1, &meanSquare, vDSP_Length(length))
                    }
                    meanSquareSum += meanSquare
                }
                let meanSquare = meanSquareSum / Float(channels)
                accum += meanSquare * Float(length)
                count += length
                frame += length
                if count >= hopFrames {
                    buckets.append((accum / Float(count)).squareRoot())
                    accum = 0
                    count = 0
                }
            }
        }
        if count > 0 {
            buckets.append((accum / Float(count)).squareRoot())
        }
        guard buckets.count > 8 else { throw CocoaError(.coderReadCorrupt) }

        // A broad percentile noise estimate adapts to quiet acoustic recordings
        // and loud compressed masters without a user-tunable threshold.
        let sorted = buckets.sorted()
        noiseFloor = sorted[min(sorted.count - 1, max(0, Int(Double(sorted.count) * 0.22)))]
        peak = sorted[min(sorted.count - 1, max(0, Int(Double(sorted.count) * 0.96)))]
        values = AcousticEnvelope.smoothed(buckets)
    }

    private static func smoothed(_ input: [Float]) -> [Float] {
        guard input.count > 4 else { return input }
        var output = input
        for index in 2..<(input.count - 2) {
            output[index] = (input[index - 2] + input[index - 1] * 2 + input[index] * 3 + input[index + 1] * 2 + input[index + 2]) / 9
        }
        return output
    }

    private var threshold: Float {
        noiseFloor + max(0.002, (peak - noiseFloor) * 0.12)
    }

    private func index(forMs ms: Int64) -> Int {
        max(0, min(values.count - 1, Int((Double(ms) / 1000) / hopSeconds)))
    }

    private func timeMs(forIndex index: Int) -> Int64 {
        Int64((Double(index) * hopSeconds * 1000).rounded())
    }

    func startEvidence(nearMs: Int64, beforeMs: Int64, afterMs: Int64) -> Int64? {
        let center = index(forMs: nearMs)
        let lower = max(1, center - Int(Double(beforeMs) / (hopSeconds * 1000)))
        let upper = min(values.count - 3, center + Int(Double(afterMs) / (hopSeconds * 1000)))
        guard upper > lower + 3 else { return nil }

        var bestIndex = center
        var bestSlope: Float = 0
        for index in lower..<upper {
            let slope = values[index + 2] - values[index]
            if slope > bestSlope {
                bestSlope = slope
                bestIndex = index
            }
        }
        let decisive = max(0.0015, (peak - noiseFloor) * 0.045)
        guard bestSlope >= decisive else { return nil }
        let plateau = min(values.count - 1, bestIndex + 2)
        guard values[plateau] >= threshold else { return nil }
        return timeMs(forIndex: bestIndex)
    }

    func endEvidence(nearMs: Int64, beforeMs: Int64, afterMs: Int64) -> Int64? {
        let center = index(forMs: nearMs)
        let lower = max(1, center - Int(Double(beforeMs) / (hopSeconds * 1000)))
        let upper = min(values.count - 3, center + Int(Double(afterMs) / (hopSeconds * 1000)))
        guard upper > lower + 3 else { return nil }

        var bestIndex = center
        var strongestDrop: Float = 0
        for index in lower..<upper {
            let drop = values[index] - values[index + 2]
            if drop > strongestDrop {
                strongestDrop = drop
                bestIndex = index + 1
            }
        }
        let decisive = max(0.0015, (peak - noiseFloor) * 0.04)
        guard strongestDrop >= decisive else { return nil }
        return timeMs(forIndex: bestIndex)
    }
}
