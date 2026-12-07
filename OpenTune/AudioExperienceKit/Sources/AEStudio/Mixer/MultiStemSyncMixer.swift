import Foundation
import AEFoundation

/// Sample-accurate multi-stem mixer.
///
/// One playhead drives every stem, so stems never drift relative to each other or to the master.
/// The mixer is a control-thread object; call it only from one task at a time.
public final class MultiStemSyncMixer: @unchecked Sendable {
    public let sampleRate: Double
    public let stems: [AEStudioStem]
    public private(set) var playheadFrame: Int

    private var settings: [String: AEStemMixSettings]
    private var strips: [String: PerStemChannelStrip]
    private let frameCount: Int

    public init(stems: [AEStudioStem], sampleRate: Double, maximumBlockFrames: Int = 4_096) throws(AEError) {
        guard !stems.isEmpty else {
            throw AEError(code: .invalidArgument, message: "A studio mix needs at least one stem.")
        }
        guard sampleRate >= 8_000 else {
            throw AEError(code: .invalidArgument, message: "Unsupported studio sample rate.")
        }
        var lengths: Set<Int> = []
        for stem in stems {
            guard stem.isValid else {
                throw AEError(code: .invalidArgument, message: "Stem \(stem.name) is malformed.")
            }
            lengths.insert(stem.frameCount)
        }
        guard lengths.count == 1 else {
            throw AEError(
                code: .invalidArgument,
                message: "Stems must share one length for sample-accurate sync; found \(lengths.sorted())."
            )
        }
        self.stems = stems
        self.sampleRate = sampleRate
        self.frameCount = lengths.first ?? 0
        self.playheadFrame = 0
        var defaultSettings: [String: AEStemMixSettings] = [:]
        var builtStrips: [String: PerStemChannelStrip] = [:]
        for stem in stems {
            defaultSettings[stem.id] = AEStemMixSettings(id: stem.id)
            builtStrips[stem.id] = PerStemChannelStrip(
                channelCount: stem.channelCount,
                sampleRate: sampleRate,
                maximumFrames: maximumBlockFrames
            )
        }
        self.settings = defaultSettings
        self.strips = builtStrips
    }

    public var totalFrames: Int { frameCount }

    public var isAtEnd: Bool { playheadFrame >= frameCount }

    public func settings(for stemID: String) -> AEStemMixSettings? { settings[stemID] }

    public func setSettings(_ newSettings: AEStemMixSettings) throws(AEError) {
        guard stems.contains(where: { $0.id == newSettings.id }) else {
            throw AEError(code: .notFound, message: "Unknown stem \(newSettings.id).")
        }
        settings[newSettings.id] = newSettings
    }

    public func updateSettings(for stemID: String, _ mutate: (inout AEStemMixSettings) -> Void) throws(AEError) {
        guard var current = settings[stemID] else {
            throw AEError(code: .notFound, message: "Unknown stem \(stemID).")
        }
        mutate(&current)
        settings[stemID] = current
    }

    public func resetMix() {
        for stem in stems {
            settings[stem.id] = AEStemMixSettings(id: stem.id)
            strips[stem.id]?.resetSmoothing(to: 1, pan: 0)
        }
    }

    public func seek(toFrame frame: Int) throws(AEError) {
        guard frame >= 0, frame <= frameCount else {
            throw AEError(code: .invalidArgument, message: "Seek frame \(frame) outside the stem length.")
        }
        playheadFrame = frame
        // A seek is a discontinuity, so faders jump to their current targets rather than ramping
        // from wherever they were before the seek.
        for stem in stems {
            if let setting = settings[stem.id] {
                strips[stem.id]?.resetSmoothing(to: setting.linearGain, pan: setting.pan)
            }
        }
    }

    /// Which stems are audible under the current solo/mute rules.
    public var audibleStemIDs: [String] {
        let anySolo = settings.values.contains { $0.isSoloed && $0.isEnabled }
        return stems.compactMap { stem in
            guard let setting = settings[stem.id] else { return nil }
            if anySolo { return setting.isSoloed && setting.isAudible ? stem.id : nil }
            return setting.isAudible ? stem.id : nil
        }
    }

    /// Renders the next block and advances the shared playhead.
    public func render(frames: Int) throws(AEError) -> [[Double]] {
        guard frames > 0 else { return [[], []] }
        let count = min(frames, max(0, frameCount - playheadFrame))
        var left = [Double](repeating: 0, count: frames)
        var right = [Double](repeating: 0, count: frames)
        if count > 0 {
            try renderInto(left: &left, right: &right, frames: count)
            playheadFrame += count
        }
        return [left, right]
    }

    /// Renders a region starting at `startFrame` without changing the playhead.
    public func renderRange(startFrame: Int, frames: Int) throws(AEError) -> [[Double]] {
        guard startFrame >= 0, frames >= 0, startFrame <= frameCount else {
            throw AEError(code: .invalidArgument, message: "renderRange outside the stem length.")
        }
        let saved = playheadFrame
        playheadFrame = startFrame
        let output = try render(frames: frames)
        playheadFrame = saved
        return output
    }

    /// Renders the whole mix deterministically from frame zero.
    public func renderAll() throws(AEError) -> [[Double]] {
        playheadFrame = 0
        for stem in stems {
            if let setting = settings[stem.id] {
                strips[stem.id]?.resetSmoothing(to: setting.linearGain, pan: setting.pan)
            }
        }
        return try render(frames: frameCount)
    }

    private func renderInto(left: inout [Double], right: inout [Double], frames: Int) throws(AEError) {
        let audible = Set(audibleStemIDs)
        left.withUnsafeMutableBufferPointer { leftBuffer in
            right.withUnsafeMutableBufferPointer { rightBuffer in
                guard let leftPointer = leftBuffer.baseAddress, let rightPointer = rightBuffer.baseAddress else { return }
                for stem in stems {
                    guard audible.contains(stem.id),
                          let setting = settings[stem.id],
                          let strip = strips[stem.id]
                    else { continue }
                    strip.accumulate(
                        channels: stem.channels,
                        frames: frames,
                        settings: setting,
                        frameOffset: playheadFrame,
                        into: leftPointer,
                        right: rightPointer
                    )
                }
            }
        }
    }
}
