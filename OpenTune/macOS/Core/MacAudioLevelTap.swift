import AVFoundation
import MediaToolbox
import OpenTuneCore

/// Applies the user's `AudioLevel` to an `AVPlayerItem` on macOS.
///
/// `AVPlayer` has no built-in gain stage, so the level is applied with an
/// `MTAudioProcessingTap` that runs the same `EffectsKernel` used by the iOS
/// engine and stream tap. A new tap is created for each track (and whenever the
/// level changes) so the audio thread never sees a target being mutated.
final class MacAudioLevelTap: @unchecked Sendable {
    private enum Layout {
        case unsupported, planar, interleaved
    }

    private let kernel = EffectsKernel()
    private let level: AudioLevel
    private var layout = Layout.unsupported
    private var channelCount = 0
    private var scratchLeft: UnsafeMutablePointer<Float>?
    private var scratchRight: UnsafeMutablePointer<Float>?
    private var scratchCapacity = 0

    deinit { releaseScratch() }

    struct Attachment: @unchecked Sendable {
        let mix: AVAudioMix
        let tap: MacAudioLevelTap
        let track: AVAssetTrack
    }

    /// `AVAsset` is not `Sendable`, but loading its tracks only reads the asset.
    /// The box lets the async track lookup cross the concurrency boundary safely.
    struct AssetBox: @unchecked Sendable {
        let asset: AVAsset
    }

    private init(level: AudioLevel) {
        self.level = level
    }

    static func make(
        for box: AssetBox,
        level: AudioLevel
    ) async -> Attachment? {
        guard level != .low else { return nil }
        guard let track = try? await box.asset.loadTracks(withMediaType: .audio).first else { return nil }
        return make(for: track, level: level)
    }

    static func make(for track: AVAssetTrack, level: AudioLevel) -> Attachment? {
        guard level != .low else { return nil }
        let context = MacAudioLevelTap(level: level)
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passRetained(context).toOpaque(),
            init: { _, clientInfo, storage in storage.pointee = clientInfo },
            finalize: { tap in
                Unmanaged<MacAudioLevelTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare: { tap, maxFrames, format in
                Unmanaged<MacAudioLevelTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                    .prepare(maxFrames: Int(maxFrames), format: format.pointee)
            },
            unprepare: { _ in },
            process: { tap, frames, _, bufferList, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, bufferList, flagsOut, nil, framesOut) == noErr else { return }
                Unmanaged<MacAudioLevelTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                    .process(bufferList, frames: Int(framesOut.pointee))
            }
        )
        var created: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(
            kCFAllocatorDefault,
            &callbacks,
            kMTAudioProcessingTapCreationFlag_PostEffects,
            &created
        )
        guard status == noErr, let created else {
            if status != noErr { Unmanaged.passUnretained(context).release() }
            return nil
        }
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.audioTapProcessor = created
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        return Attachment(mix: mix, tap: context, track: track)
    }

    private func releaseScratch() {
        scratchLeft?.deallocate()
        scratchRight?.deallocate()
        scratchLeft = nil
        scratchRight = nil
        scratchCapacity = 0
    }

    private func prepare(maxFrames: Int, format: AudioStreamBasicDescription) {
        releaseScratch()
        let isFloat = format.mFormatID == kAudioFormatLinearPCM
            && format.mFormatFlags & kAudioFormatFlagIsFloat != 0
            && format.mBitsPerChannel == 32
            && format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0
        channelCount = Int(format.mChannelsPerFrame)
        guard isFloat, channelCount >= 1, channelCount <= 2 else {
            layout = .unsupported
            return
        }
        if format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 || channelCount == 1 {
            layout = .planar
        } else {
            layout = .interleaved
            let capacity = max(maxFrames, 4_096)
            scratchLeft = .allocate(capacity: capacity)
            scratchRight = .allocate(capacity: capacity)
            scratchCapacity = capacity
        }
        kernel.prepare(sampleRate: format.mSampleRate)
        kernel.setTarget(EffectsKernelParameter.values(
            profile: .neutral,
            bypassed: false,
            fullChain: false,
            trackGainDb: 0,
            limiter: level.usesLimiter,
            levelGainDb: level.gainDb
        ))
    }

    private func process(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        guard frames > 0 else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        switch layout {
        case .unsupported:
            return
        case .planar:
            guard buffers.count >= 1, let left = buffers[0].mData else { return }
            let right = buffers.count > 1 ? buffers[1].mData : nil
            kernel.process(
                left: left.assumingMemoryBound(to: Float.self),
                right: right?.assumingMemoryBound(to: Float.self),
                frames: min(frames, Int(buffers[0].mDataByteSize) / MemoryLayout<Float>.size)
            )
        case .interleaved:
            guard buffers.count >= 1,
                  let data = buffers[0].mData,
                  let left = scratchLeft,
                  let right = scratchRight else { return }
            let samples = data.assumingMemoryBound(to: Float.self)
            let count = min(frames, scratchCapacity, Int(buffers[0].mDataByteSize) / (2 * MemoryLayout<Float>.size))
            for i in 0..<count {
                left[i] = samples[2 * i]
                right[i] = samples[2 * i + 1]
            }
            kernel.process(left: left, right: right, frames: count)
            for i in 0..<count {
                samples[2 * i] = left[i]
                samples[2 * i + 1] = right[i]
            }
        }
    }
}
