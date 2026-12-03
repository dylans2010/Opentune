import AVFoundation
import OpenTuneCore

struct EngineTransition: @unchecked Sendable {
    let mixStartFrame: AVAudioFramePosition
    let overlap: AVAudioPCMBuffer
    let fadeIn: AVAudioPCMBuffer?
    let entryFrame: AVAudioFramePosition
    let plan: TransitionPlan

    var handoverFrame: AVAudioFramePosition { mixStartFrame + AVAudioFramePosition(overlap.frameLength) }
    var resumeFrame: AVAudioFramePosition { entryFrame + AVAudioFramePosition(fadeIn?.frameLength ?? 0) }
}

enum TransitionMixBuilder {
    static func read(_ file: AVAudioFile, from start: AVAudioFramePosition, frames: AVAudioFrameCount) throws -> AVAudioPCMBuffer? {
        guard frames > 0, start >= 0, start < file.length,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else { return nil }
        file.framePosition = start
        let wanted = AVAudioFrameCount(min(AVAudioFramePosition(frames), file.length - start))
        while buffer.frameLength < wanted {
            let before = buffer.frameLength
            guard let chunk = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: min(32_768, wanted - before)) else { break }
            try file.read(into: chunk, frameCount: chunk.frameCapacity)
            guard chunk.frameLength > 0, let source = chunk.floatChannelData, let target = buffer.floatChannelData else { break }
            for channel in 0..<Int(file.processingFormat.channelCount) {
                memcpy(target[channel] + Int(before), source[channel], Int(chunk.frameLength) * MemoryLayout<Float>.size)
            }
            buffer.frameLength = before + chunk.frameLength
        }
        return buffer.frameLength > 0 ? buffer : nil
    }

    static func slice(_ buffer: AVAudioPCMBuffer, from offset: AVAudioFrameCount) -> AVAudioPCMBuffer? {
        guard offset < buffer.frameLength,
              let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength - offset),
              let source = buffer.floatChannelData, let target = copy.floatChannelData else { return nil }
        let frames = buffer.frameLength - offset
        for channel in 0..<Int(buffer.format.channelCount) {
            memcpy(target[channel], source[channel] + Int(offset), Int(frames) * MemoryLayout<Float>.size)
        }
        copy.frameLength = frames
        return copy
    }

    /// Whether the two files can be premixed sample-accurately: both must decode
    /// and share an identical processing format that is float32 non-interleaved.
    /// Metadata-only (no audio is read), so callers can report honestly — before
    /// playback — whether the pair will get a premix or fall back to the
    /// two-player fade, instead of claiming a premix that `build` would refuse.
    static func canPremix(outgoing: URL, incoming: URL) -> Bool {
        guard let out = try? AVAudioFile(forReading: outgoing),
              let next = try? AVAudioFile(forReading: incoming),
              out.processingFormat == next.processingFormat,
              out.processingFormat.commonFormat == .pcmFormatFloat32,
              !out.processingFormat.isInterleaved,
              out.processingFormat.sampleRate > 0 else { return false }
        return true
    }

    private struct SVF2Pole {
        var ic1eq: Float = 0
        var ic2eq: Float = 0

        mutating func process(_ x: Float, g: Float, k: Float = 1.41421356) -> (low: Float, high: Float) {
            let a1 = 1 / (1 + g * (g + k))
            let a2 = g * a1
            let a3 = g * a2
            let v3 = x - ic2eq
            let v1 = a1 * ic1eq + a2 * v3
            let v2 = ic2eq + a2 * ic1eq + a3 * v3
            ic1eq = 2 * v1 - ic1eq
            ic2eq = 2 * v2 - ic2eq
            let high = x - k * v1 - v2
            return (v2, high)
        }
    }

    @inline(__always)
    private static func svfCoefficient(cutoffHz: Float, sampleRate: Float) -> Float {
        let clamped = min(max(cutoffHz, 15), sampleRate * 0.45)
        return tanf(.pi * clamped / sampleRate)
    }

    @inline(__always)
    private static func softLimit(_ sample: Float) -> Float {
        let threshold: Float = 0.92
        let magnitude = abs(sample)
        guard magnitude > threshold else { return sample }
        let headroom: Float = 0.08
        let limited = threshold + headroom * tanhf((magnitude - threshold) / headroom)
        return sample < 0 ? -limited : limited
    }

    static func build(
        outgoing: URL,
        incoming: URL,
        plan: TransitionPlan,
        outgoingGain: Float = 1.0,
        incomingGain: Float = 1.0
    ) -> EngineTransition? {
        guard let out = try? AVAudioFile(forReading: outgoing), let next = try? AVAudioFile(forReading: incoming),
              out.processingFormat == next.processingFormat, out.processingFormat.commonFormat == .pcmFormatFloat32,
              !out.processingFormat.isInterleaved else { return nil }
        let rate = out.processingFormat.sampleRate
        guard rate > 0 else { return nil }
        let fadeFrames = AVAudioFramePosition(plan.fadeDuration * rate)
        let delayFrames = AVAudioFramePosition(plan.incomingEntryDelay * rate)
        let mixStart = AVAudioFramePosition(plan.outgoingFadeStart * rate)
        let incomingStart = AVAudioFramePosition(plan.incomingStart * rate)
        let overlapFrames = fadeFrames - delayFrames
        guard fadeFrames > 0, delayFrames >= 0, overlapFrames >= 0, mixStart >= 0, mixStart + fadeFrames <= out.length,
              incomingStart >= 0, incomingStart + fadeFrames + AVAudioFramePosition(rate) < next.length,
              fadeFrames < AVAudioFramePosition(UInt32.max / 4),
              let mix = try? read(out, from: mixStart, frames: AVAudioFrameCount(fadeFrames)),
              mix.frameLength == AVAudioFrameCount(fadeFrames),
              let head = try? read(next, from: incomingStart, frames: AVAudioFrameCount(fadeFrames)),
              head.frameLength == AVAudioFrameCount(fadeFrames),
              let mixData = mix.floatChannelData, let headData = head.floatChannelData else { return nil }
        let channels = Int(out.processingFormat.channelCount)
        let delay = Int(delayFrames)
        let total = Int(fadeFrames)
        let sampleRateF = Float(rate)
        let effectiveIncomingGain = incomingGain == 1.0 ? Float(plan.incomingGainCompensation) : incomingGain
        let useEQ = plan.eqStyle != .off && total > delay
        let warmSweep = plan.eqStyle == .warmSweep
        var outHPF = [SVF2Pole](repeating: SVF2Pole(), count: useEQ ? channels : 0)
        var outLPF = [SVF2Pole](repeating: SVF2Pole(), count: useEQ && warmSweep ? channels : 0)
        var inHPF = [SVF2Pole](repeating: SVF2Pole(), count: useEQ ? channels : 0)
        var inLPF = [SVF2Pole](repeating: SVF2Pole(), count: useEQ && warmSweep ? channels : 0)
        let overlapSpan = Float(max(1, total - delay))

        for frame in 0..<total {
            let time = Double(frame) / rate
            let outGain = Float(plan.outgoingGain(at: time)) * outgoingGain
            if frame >= delay {
                let inGain = Float(plan.incomingGain(at: time)) * effectiveIncomingGain
                if useEQ {
                    let p = min(max(Float(frame - delay) / overlapSpan, 0), 1)
                    let smooth = p * p * (3 - 2 * p)
                    let outHPFCutoff = 24 + (240 - 24) * smooth
                    let outHPFG = svfCoefficient(cutoffHz: outHPFCutoff, sampleRate: sampleRateF)
                    let outWet: Float = p < 0.1 ? p / 0.1 : 1

                    let inHPFProgress = min(p / 0.75, 1)
                    let inHPFSmooth = inHPFProgress * inHPFProgress * (3 - 2 * inHPFProgress)
                    let inHPFCutoff = 220 - (220 - 24) * inHPFSmooth
                    let inHPFG = svfCoefficient(cutoffHz: inHPFCutoff, sampleRate: sampleRateF)
                    let inWet: Float = p > 0.85 ? (1 - p) / 0.15 : 1

                    let outLPFG: Float
                    let inLPFG: Float
                    if warmSweep {
                        let outLPFProgress = max(0, (p - 0.35) / 0.65)
                        let outLPFCutoff = 20000 - (20000 - 7500) * outLPFProgress
                        outLPFG = svfCoefficient(cutoffHz: outLPFCutoff, sampleRate: sampleRateF)

                        let inLPFProgress = min(p / 0.65, 1)
                        let inLPFCutoff = 5500 + (20000 - 5500) * inLPFProgress
                        inLPFG = svfCoefficient(cutoffHz: inLPFCutoff, sampleRate: sampleRateF)
                    } else {
                        outLPFG = 0
                        inLPFG = 0
                    }

                    for channel in 0..<channels {
                        let outDry = mixData[channel][frame]
                        var outFiltered = outHPF[channel].process(outDry, g: outHPFG).high
                        if warmSweep {
                            outFiltered = outLPF[channel].process(outFiltered, g: outLPFG).low
                        }
                        let outSample = outDry + (outFiltered - outDry) * outWet

                        let inDry = headData[channel][frame - delay]
                        var inFiltered = inHPF[channel].process(inDry, g: inHPFG).high
                        if warmSweep {
                            inFiltered = inLPF[channel].process(inFiltered, g: inLPFG).low
                        }
                        let inSample = inDry + (inFiltered - inDry) * inWet

                        mixData[channel][frame] = softLimit(outSample * outGain + inSample * inGain)
                    }
                } else {
                    for channel in 0..<channels {
                        mixData[channel][frame] = softLimit(mixData[channel][frame] * outGain + headData[channel][frame - delay] * inGain)
                    }
                }
            } else {
                for channel in 0..<channels { mixData[channel][frame] *= outGain }
            }
        }
        var fadeIn: AVAudioPCMBuffer?
        if delay > 0 {
            guard let rest = slice(head, from: AVAudioFrameCount(overlapFrames)), let restData = rest.floatChannelData else { return nil }
            for frame in 0..<Int(rest.frameLength) {
                let gain = Float(plan.incomingGain(at: Double(total + frame) / rate)) * effectiveIncomingGain
                for channel in 0..<channels { restData[channel][frame] *= gain }
            }
            fadeIn = rest
        }
        return EngineTransition(mixStartFrame: mixStart, overlap: mix, fadeIn: fadeIn, entryFrame: incomingStart + overlapFrames, plan: plan)
    }

    static func preview(
        outgoing: URL,
        incoming: URL,
        plan: TransitionPlan,
        lead: Double,
        tail: Double,
        outgoingGain: Float = 1.0,
        incomingGain: Float = 1.0
    ) -> AVAudioPCMBuffer? {
        guard let transition = build(
            outgoing: outgoing,
            incoming: incoming,
            plan: plan,
            outgoingGain: outgoingGain,
            incomingGain: incomingGain
        ),
              let out = try? AVAudioFile(forReading: outgoing), let next = try? AVAudioFile(forReading: incoming) else { return nil }
        let format = out.processingFormat
        let rate = format.sampleRate
        let leadFrames = min(transition.mixStartFrame, AVAudioFramePosition(lead * rate))
        let tailFrames = max(0, min(next.length - transition.resumeFrame, AVAudioFramePosition(tail * rate)))
        var parts: [AVAudioPCMBuffer] = []
        if leadFrames > 0, let before = try? read(out, from: transition.mixStartFrame - leadFrames, frames: AVAudioFrameCount(leadFrames)) {
            if outgoingGain != 1.0, let data = before.floatChannelData {
                for channel in 0..<Int(format.channelCount) {
                    for frame in 0..<Int(before.frameLength) { data[channel][frame] *= outgoingGain }
                }
            }
            parts.append(before)
        }
        parts.append(transition.overlap)
        if let fadeIn = transition.fadeIn { parts.append(fadeIn) }
        let effectiveIncomingGain = incomingGain == 1.0 ? Float(plan.incomingGainCompensation) : incomingGain
        if tailFrames > 0, let after = try? read(next, from: transition.resumeFrame, frames: AVAudioFrameCount(tailFrames)) {
            if effectiveIncomingGain != 1.0, let data = after.floatChannelData {
                for channel in 0..<Int(format.channelCount) {
                    for frame in 0..<Int(after.frameLength) { data[channel][frame] *= effectiveIncomingGain }
                }
            }
            parts.append(after)
        }
        let total = parts.reduce(AVAudioFrameCount(0)) { $0 + $1.frameLength }
        guard let result = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: total), let target = result.floatChannelData else { return nil }
        var offset = 0
        for part in parts {
            guard let source = part.floatChannelData else { continue }
            for channel in 0..<Int(format.channelCount) {
                memcpy(target[channel] + offset, source[channel], Int(part.frameLength) * MemoryLayout<Float>.size)
            }
            offset += Int(part.frameLength)
        }
        let edge = min(Int(rate * 0.03), offset / 4)
        if edge > 0 {
            for channel in 0..<Int(format.channelCount) {
                for i in 0..<edge {
                    let gain = Float(i) / Float(edge)
                    target[channel][i] *= gain
                    target[channel][offset - 1 - i] *= gain
                }
            }
        }
        result.frameLength = AVAudioFrameCount(offset)
        return result
    }
}
