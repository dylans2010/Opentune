import Foundation
import AEFoundation

/// A single stem's channel strip: 3-band EQ, smoothed gain and pan.
///
/// The strip owns all filter state, so seeking does not reset it, and fader moves are ramped over
/// the first 256 frames of a block to prevent zipper noise. It never allocates during a render
/// after the buffers are sized.
final class PerStemChannelStrip {
    private let channelCount: Int
    private let sampleRate: Double
    private var low: [AESimpleBiquad]
    private var mid: [AESimpleBiquad]
    private var high: [AESimpleBiquad]
    private var stateLow: [UnsafeMutablePointer<Double>]
    private var stateMid: [UnsafeMutablePointer<Double>]
    private var stateHigh: [UnsafeMutablePointer<Double>]
    private var scratch: [UnsafeMutablePointer<Double>]
    private var temporary: UnsafeMutablePointer<Double>
    private var capacity: Int
    private var currentGain: Double
    private var currentPan: Double

    init(channelCount: Int, sampleRate: Double, maximumFrames: Int) {
        self.channelCount = max(1, channelCount)
        self.sampleRate = sampleRate
        low = Array(repeating: AESimpleBiquad(), count: self.channelCount)
        mid = Array(repeating: AESimpleBiquad(), count: self.channelCount)
        high = Array(repeating: AESimpleBiquad(), count: self.channelCount)
        stateLow = (0..<self.channelCount).map { _ in .allocate(capacity: 4) }
        stateMid = (0..<self.channelCount).map { _ in .allocate(capacity: 4) }
        stateHigh = (0..<self.channelCount).map { _ in .allocate(capacity: 4) }
        capacity = max(1, maximumFrames)
        scratch = (0..<self.channelCount).map { _ in .allocate(capacity: max(1, maximumFrames)) }
        temporary = .allocate(capacity: max(1, maximumFrames))
        for index in 0..<self.channelCount {
            stateLow[index].initialize(repeating: 0, count: 4)
            stateMid[index].initialize(repeating: 0, count: 4)
            stateHigh[index].initialize(repeating: 0, count: 4)
            scratch[index].initialize(repeating: 0, count: capacity)
        }
        temporary.initialize(repeating: 0, count: capacity)
        currentGain = 1
        currentPan = 0
    }

    deinit {
        for pointer in stateLow { pointer.deallocate() }
        for pointer in stateMid { pointer.deallocate() }
        for pointer in stateHigh { pointer.deallocate() }
        for pointer in scratch { pointer.deallocate() }
        temporary.deallocate()
    }

    func resetSmoothing(to gain: Double, pan: Double) {
        currentGain = gain
        currentPan = pan
    }

    /// Adds this stem's stereo contribution into `left`/`right`.
    ///
    /// - Parameters:
    ///   - channels: non-interleaved source planes.
    ///   - frames: frames to render from `frameOffset`.
    ///   - settings: fader, pan and EQ state for this block.
    ///   - frameOffset: start frame inside the source planes.
    func accumulate(
        channels: [[Double]],
        frames: Int,
        settings: AEStemMixSettings,
        frameOffset: Int,
        into left: UnsafeMutablePointer<Double>,
        right: UnsafeMutablePointer<Double>
    ) {
        guard frames > 0, !channels.isEmpty else { return }
        if frames > capacity { ensureCapacity(frames) }

        configureIfNeeded(settings: settings)

        let available = max(0, (channels.first?.count ?? 0) - frameOffset)
        let count = min(frames, available)
        guard count > 0 else { return }

        for channel in 0..<channelCount {
            let source = channels[min(channel, channels.count - 1)]
            source.withUnsafeBufferPointer { input in
                guard let base = input.baseAddress else { return }
                let pointer = base.advanced(by: min(frameOffset, source.count))
                for index in 0..<count { scratch[channel][index] = pointer[index] }
            }
            if settings.eqLowDB != 0 {
                low[channel].processInPlace(scratch[channel], frames: count, state: stateLow[channel])
            }
            if settings.eqMidDB != 0 {
                mid[channel].processInPlace(scratch[channel], frames: count, state: stateMid[channel])
            }
            if settings.eqHighDB != 0 {
                high[channel].processInPlace(scratch[channel], frames: count, state: stateHigh[channel])
            }
        }

        let targetGain = settings.linearGain
        let targetPan = settings.pan
        let startGain = currentGain
        let startPan = currentPan
        let rampFrames = max(1, min(count, 256))
        let gainStep = (targetGain - startGain) / Double(rampFrames)
        let panStep = (targetPan - startPan) / Double(rampFrames)

        let leftChannel = scratch[0]
        let rightChannel = scratch[channelCount > 1 ? 1 : 0]

        for frame in 0..<count {
            let gain: Double
            let pan: Double
            if frame < rampFrames {
                gain = startGain + gainStep * Double(frame + 1)
                pan = startPan + panStep * Double(frame + 1)
            } else {
                gain = targetGain
                pan = targetPan
            }
            // Equal-power balance keeps the perceived level constant while panning.
            let angle = (pan + 1) * Double.pi / 4
            let leftGain = gain * cos(angle)
            let rightGain = gain * sin(angle)
            left[frame] += leftChannel[frame] * leftGain
            right[frame] += rightChannel[frame] * rightGain
        }

        currentGain = targetGain
        currentPan = targetPan
    }

    private func configureIfNeeded(settings: AEStemMixSettings) {
        for channel in 0..<channelCount {
            low[channel].setLowShelf(sampleRate: sampleRate, frequency: 200, gainDB: settings.eqLowDB)
            mid[channel].setPeaking(sampleRate: sampleRate, frequency: 1_000, gainDB: settings.eqMidDB)
            high[channel].setHighShelf(sampleRate: sampleRate, frequency: 6_000, gainDB: settings.eqHighDB)
        }
    }

    private func ensureCapacity(_ frames: Int) {
        for pointer in scratch { pointer.deallocate() }
        temporary.deallocate()
        capacity = frames
        scratch = (0..<channelCount).map { _ in .allocate(capacity: frames) }
        temporary = .allocate(capacity: frames)
        for pointer in scratch { pointer.initialize(repeating: 0, count: frames) }
        temporary.initialize(repeating: 0, count: frames)
    }
}

extension AESimpleBiquad {
    /// Direct-form I processing that writes the filtered result back into `buffer`.
    func processInPlace(_ buffer: UnsafeMutablePointer<Double>, frames: Int, state: UnsafeMutablePointer<Double>) {
        var x1 = state[0], x2 = state[1], y1 = state[2], y2 = state[3]
        for frame in 0..<frames {
            let x = buffer[frame]
            let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x
            y2 = y1; y1 = y
            buffer[frame] = y
        }
        state[0] = x1; state[1] = x2; state[2] = y1; state[3] = y2
    }
}
