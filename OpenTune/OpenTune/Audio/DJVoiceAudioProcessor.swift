import AVFoundation
import AudioToolbox
import Foundation
import OpenTuneCore

/// Offline post-processing of generated DJ voice speech.
///
/// Only ever processes generated speech files — never music. The chain is
/// native AVFoundation units only (time-pitch, EQ, dynamics, reverb) rendered
/// offline through an `AVAudioEngine` in manual-rendering mode, followed by a
/// measured peak-normalize/limit pass so processed speech can never clip.
///
/// Honest stage reporting: `appliedStages` lists only the stages that really
/// ran. A stage whose parameters are flat (EQ all 0 dB, compression 1:1,
/// reverb mix 0) is bypassed and not reported; a stage that cannot run is
/// skipped and recorded in the result instead of being claimed.
///
/// Runs entirely off the main actor. Cancellation-aware: a cancelled task
/// stops rendering and throws `.cancelled`.
struct DJVoiceAudioProcessor: Sendable {

    /// Hard peak ceiling for processed speech. Normalization targets this
    /// level and limiting never lets a peak exceed it.
    static let peakCeilingDb: Float = -1.0

    /// Largest upward normalization boost. Caps how much quiet speech is
    /// amplified so processing never turns near-silence into loud noise.
    static let maxNormalizationBoostDb: Float = 12.0

    func process(
        fileURL: URL,
        config: DJVoiceProcessingConfig,
        preset: DJVoiceProcessingPreset
    ) async throws -> DJVoiceProcessedAudio {
        let resolved = Self.resolvedConfig(preset: preset, custom: config)
        return try await Task.detached(priority: .utility) {
            try Self.render(fileURL: fileURL, config: resolved)
        }.value
    }

    // MARK: - Preset mapping

    /// Maps a processing preset to a concrete config using the preset's own
    /// canonical values (`DJVoiceProcessingPreset.config()`). `.custom`
    /// returns `nil` there, so the profile's config is used as-is.
    static func resolvedConfig(
        preset: DJVoiceProcessingPreset,
        custom: DJVoiceProcessingConfig
    ) -> DJVoiceProcessingConfig {
        preset.config() ?? custom
    }

    // MARK: - Offline render

    private nonisolated static func render(
        fileURL: URL,
        config: DJVoiceProcessingConfig
    ) throws -> DJVoiceProcessedAudio {
        if Task.isCancelled { throw DJVoiceProcessingError.cancelled }
        let source: AVAudioFile
        do {
            source = try AVAudioFile(forReading: fileURL)
        } catch {
            throw DJVoiceProcessingError.fileUnreadable
        }
        let sourceFormat = source.processingFormat
        guard sourceFormat.sampleRate > 0, sourceFormat.channelCount > 0, source.length > 0 else {
            throw DJVoiceProcessingError.unsupportedFormat
        }

        // The chain is always stereo: AVAudioUnitReverb rejects mono, and the
        // voice player plays the result back as stereo.
        guard let renderFormat = AVAudioFormat(
            standardFormatWithSampleRate: sourceFormat.sampleRate, channels: 2
        ) else {
            throw DJVoiceProcessingError.unsupportedFormat
        }

        let engine = AVAudioEngine()
        let playerNode = AVAudioPlayerNode()
        let timePitch = AVAudioUnitTimePitch()
        let eq = AVAudioUnitEQ(numberOfBands: 3)
        let dynamics = Self.dynamicsUnit()
        let reverb = AVAudioUnitReverb()
        engine.attach(playerNode)
        engine.attach(timePitch)
        engine.attach(eq)
        engine.attach(dynamics)
        engine.attach(reverb)

        var appliedStages: [String] = []
        var skippedStages: [String] = []

        let pitchActive = config.pitchSemitones != 0
        if pitchActive {
            timePitch.pitch = Float(config.pitchSemitones * 100)
            timePitch.rate = 1.0
            appliedStages.append("pitch(\(config.pitchSemitones) st)")
        } else {
            timePitch.bypass = true
        }

        let eqActive = config.eqLowDb != 0 || config.eqMidDb != 0 || config.eqHighDb != 0
        if eqActive {
            configureEQ(eq, config: config)
            appliedStages.append("eq(low \(formatDb(config.eqLowDb)), mid \(formatDb(config.eqMidDb)), high \(formatDb(config.eqHighDb)))")
        } else {
            eq.bypass = true
        }

        let compressionActive = config.compressionRatio > 1.01
        if compressionActive && Self.configureDynamics(dynamics, ratio: config.compressionRatio) {
            appliedStages.append("compression(\u{2248}\(formatRatio(config.compressionRatio)):1)")
        } else {
            dynamics.bypass = true
            if compressionActive {
                skippedStages.append("compression (unit unavailable)")
            }
        }

        let reverbActive = config.reverbMix > 0.001
        if reverbActive {
            reverb.loadFactoryPreset(.smallRoom)
            reverb.wetDryMix = Float(min(1, max(0, config.reverbMix)) * 50)
            appliedStages.append("reverb(mix \(formatRatio(config.reverbMix)))")
        } else {
            reverb.bypass = true
            skippedStages.append("reverb (mix 0)")
        }

        engine.connect(playerNode, to: timePitch, format: renderFormat)
        engine.connect(timePitch, to: eq, format: renderFormat)
        engine.connect(eq, to: dynamics, format: renderFormat)
        engine.connect(dynamics, to: reverb, format: renderFormat)
        engine.connect(reverb, to: engine.mainMixerNode, format: renderFormat)

        do {
            try engine.enableManualRenderingMode(.offline, format: renderFormat, maximumFrameCount: 4096)
        } catch {
            throw DJVoiceProcessingError.engineUnavailable
        }
        playerNode.scheduleFile(source, at: nil)
        do {
            try engine.start()
        } catch {
            throw DJVoiceProcessingError.engineUnavailable
        }
        defer { engine.stop() }
        playerNode.play()

        let reverbTailFrames: AVAudioFrameCount = reverbActive
            ? AVAudioFrameCount(renderFormat.sampleRate * 0.35)
            : 0
        let targetFrames = AVAudioFrameCount(source.length) + reverbTailFrames

        let rendered: RenderedAudio
        do {
            rendered = try renderLoop(engine: engine, format: renderFormat, targetFrames: targetFrames)
        } catch let error as DJVoiceProcessingError {
            throw error
        } catch {
            throw DJVoiceProcessingError.renderFailed
        }
        guard rendered.frameCount > 0 else {
            throw DJVoiceProcessingError.renderFailed
        }

        // Peak measurement + gain: the configured gain, then normalization
        // toward the ceiling when enabled, then a hard limiter so the peak
        // can never exceed the ceiling. All three collapse into one linear
        // scale applied to the rendered samples.
        var gainDb = Float(config.gainDb)
        var peakDb = linearToDb(rendered.peak)
        if config.normalizationEnabled {
            let boost = min(maxNormalizationBoostDb, peakCeilingDb - peakDb)
            gainDb += boost
            peakDb += boost
            appliedStages.append("normalization(\(peakCeilingDb) dBFS peak)")
        }
        if peakDb > peakCeilingDb {
            let cut = peakCeilingDb - peakDb
            gainDb += cut
            peakDb += cut
            appliedStages.append("limiting(\(formatDb(cut)))")
        }
        if config.gainDb != 0 {
            appliedStages.append("gain(\(formatDb(Float(config.gainDb))))")
        }
        let linearGain = dbToLinear(gainDb)

        let outputURL = outputURL(for: fileURL, config: config)
        do {
            try writeWAV(
                samples: rendered.samples, frameCount: rendered.frameCount,
                format: renderFormat, gain: linearGain, outputURL: outputURL
            )
        } catch {
            throw DJVoiceProcessingError.renderFailed
        }

        return DJVoiceProcessedAudio(
            fileURL: outputURL,
            duration: Double(rendered.frameCount) / renderFormat.sampleRate,
            peakDb: peakDb,
            appliedStages: appliedStages,
            skippedStages: skippedStages
        )
    }

    private struct RenderedAudio {
        var samples: [Float]
        var frameCount: AVAudioFrameCount
        var peak: Float
    }

    private nonisolated static func renderLoop(
        engine: AVAudioEngine,
        format: AVAudioFormat,
        targetFrames: AVAudioFrameCount
    ) throws -> RenderedAudio {
        let channelCount = Int(format.channelCount)
        var samples: [Float] = []
        samples.reserveCapacity(Int(targetFrames) * channelCount)
        var peak: Float = 0
        var totalFrames: AVAudioFrameCount = 0
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else {
            throw DJVoiceProcessingError.renderFailed
        }
        while totalFrames < targetFrames {
            if Task.isCancelled { throw DJVoiceProcessingError.cancelled }
            let remaining = targetFrames - totalFrames
            let requestFrames = min(4096, remaining)
            let status = try engine.renderOffline(requestFrames, to: buffer)
            let frames = buffer.frameLength
            if frames == 0 { break }
            if frames > 0, let channels = buffer.floatChannelData {
                for frame in 0..<Int(frames) {
                    for channel in 0..<channelCount {
                        let value = channels[channel][frame]
                        samples.append(value)
                        let magnitude = abs(value)
                        if magnitude > peak { peak = magnitude }
                    }
                }
                totalFrames += frames
            }
            if status == .insufficientDataFromInputNode { break }
            if status == .error { throw DJVoiceProcessingError.renderFailed }
        }
        return RenderedAudio(samples: samples, frameCount: totalFrames, peak: peak)
    }

    /// Apple's Dynamics Processor effect unit, built from its component
    /// description because AVFoundation's typed wrapper is macOS-only.
    private nonisolated static func dynamicsUnit() -> AVAudioUnitEffect {
        let description = AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_DynamicsProcessor,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        return AVAudioUnitEffect(audioComponentDescription: description)
    }

    /// Sets the Dynamics Processor's real parameters. The unit has no direct
    /// ratio parameter, so the ratio target is expressed as the headroom
    /// below the -18 dB threshold: a lower headroom compresses harder.
    @discardableResult
    private nonisolated static func configureDynamics(
        _ unit: AVAudioUnitEffect, ratio: Double
    ) -> Bool {
        guard let tree = unit.auAudioUnit.parameterTree else { return false }
        func set(_ address: AUParameterAddress, _ value: AUValue) {
            tree.parameter(withAddress: address)?.value = value
        }
        let headroom = min(40, max(0.1, 20 / max(ratio - 1, 0.05)))
        set(AUParameterAddress(kDynamicsProcessorParam_Threshold), -18)
        set(AUParameterAddress(kDynamicsProcessorParam_HeadRoom), AUValue(headroom))
        set(AUParameterAddress(kDynamicsProcessorParam_AttackTime), 0.003)
        set(AUParameterAddress(kDynamicsProcessorParam_ReleaseTime), 0.25)
        set(AUParameterAddress(kDynamicsProcessorParam_OverallGain), 0)
        return tree.parameter(withAddress: AUParameterAddress(kDynamicsProcessorParam_Threshold)) != nil
    }

    private nonisolated static func configureEQ(_ eq: AVAudioUnitEQ, config: DJVoiceProcessingConfig) {
        let bands = eq.bands
        guard bands.count >= 3 else { return }
        bands[0].filterType = .lowShelf
        bands[0].frequency = 200
        bands[0].gain = Float(config.eqLowDb)
        bands[0].bandwidth = 1.0
        bands[0].bypass = config.eqLowDb == 0
        bands[1].filterType = .parametric
        bands[1].frequency = 1_000
        bands[1].gain = Float(config.eqMidDb)
        bands[1].bandwidth = 1.0
        bands[1].bypass = config.eqMidDb == 0
        bands[2].filterType = .highShelf
        bands[2].frequency = 8_000
        bands[2].gain = Float(config.eqHighDb)
        bands[2].bandwidth = 1.0
        bands[2].bypass = config.eqHighDb == 0
    }

    private nonisolated static func outputURL(for sourceURL: URL, config: DJVoiceProcessingConfig) -> URL {
        let directory = FeatureCacheDirectory.url("DJVoiceProcessed")
        let stem = sourceURL.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
        let name = "\(config.fingerprint())-\(stem).wav"
        return directory.appendingPathComponent(name)
    }

    private nonisolated static func writeWAV(
        samples: [Float],
        frameCount: AVAudioFrameCount,
        format: AVAudioFormat,
        gain: Float,
        outputURL: URL
    ) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let file = try AVAudioFile(forWriting: outputURL, settings: settings)
        guard let floatFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 2, interleaved: false
        ), let buffer = AVAudioPCMBuffer(pcmFormat: floatFormat, frameCapacity: frameCount) else {
            throw DJVoiceProcessingError.renderFailed
        }
        buffer.frameLength = frameCount
        guard let channels = buffer.floatChannelData else {
            throw DJVoiceProcessingError.renderFailed
        }
        let frames = Int(frameCount)
        for frame in 0..<frames {
            channels[0][frame] = samples[frame * 2] * gain
            channels[1][frame] = samples[frame * 2 + 1] * gain
        }
        try file.write(from: buffer)
    }

    private nonisolated static func linearToDb(_ linear: Float) -> Float {
        guard linear > 0 else { return -120 }
        return 20 * log10(linear)
    }

    private nonisolated static func dbToLinear(_ db: Float) -> Float {
        pow(10, db / 20)
    }

    private nonisolated static func formatDb(_ value: some BinaryFloatingPoint) -> String {
        String(format: "%+.1f dB", Double(value))
    }

    private nonisolated static func formatRatio(_ value: some BinaryFloatingPoint) -> String {
        String(format: "%.1f", Double(value))
    }
}

/// The result of processing one generated speech file. `appliedStages` names
/// only the stages that really ran; `skippedStages` names the stages that
/// were bypassed or unavailable, so nothing is ever reported as processed
/// when it was not. `peakDb` is `nil` when the audio was not measured — for
/// example a line played unprocessed after the chain failed.
struct DJVoiceProcessedAudio: Sendable {
    var fileURL: URL
    var duration: TimeInterval
    var peakDb: Float?
    var appliedStages: [String]
    var skippedStages: [String] = []
}

enum DJVoiceProcessingError: Error, Sendable {
    case fileUnreadable
    case unsupportedFormat
    case engineUnavailable
    case renderFailed
    case cancelled
}
