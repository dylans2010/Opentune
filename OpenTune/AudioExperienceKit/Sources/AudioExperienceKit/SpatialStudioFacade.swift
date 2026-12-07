import Foundation

import AESpatial
import AEStudio

// MARK: - Spatial

public extension AudioExperience {

    /// Renders a scene offline to a higher-order ambisonics soundfield.
    func renderImmersive(
        scene: AESceneGraph,
        pcm: AEFloatPCM,
        order: Int? = nil
    ) async throws(AEError) -> AEFloatPCM {
        try await spatial.render(scene: scene, pcm: pcm, order: order, atTick: 0)
    }

    /// Builds a binaural filter bank from a real HRIR set (measured or labelled synthetic).
    func binauralFilters(for hrtf: AEHRIRSet, order: Int? = nil) async throws(AEError) -> AEBinauralFilterBank {
        try await spatial.binauralFilters(for: hrtf, order: order)
    }

    /// Renders a soundfield to headphones with the supplied bank.
    func renderBinaural(soundfield: AEFloatPCM, bank: AEBinauralFilterBank) async throws(AEError) -> AEFloatPCM {
        try await spatial.binauralRender(soundfield: soundfield, bank: bank)
    }

    /// Decodes a soundfield to the given speaker layout using max-rE weighted projection.
    func decodeSpeakers(
        soundfield: AEFloatPCM,
        speakers: [AESpeaker],
        order: Int? = nil
    ) async throws(AEError) -> AEFloatPCM {
        try await spatial.decodeAllRAD(soundfield: soundfield, speakers: speakers, order: order)
    }

    /// Rotates the whole soundfield for head tracking. O(1) in object count.
    func rotateSoundfield(
        _ soundfield: AEFloatPCM,
        yaw: Double,
        pitch: Double = 0,
        roll: Double = 0
    ) async throws(AEError) -> AEFloatPCM {
        try await spatial.rotate(soundfield: soundfield, yaw: yaw, pitch: pitch, roll: roll)
    }

    /// Honest stereo→immersive decomposer. The result says it was derived from stereo.
    func stereoImmersive(left: [Float], right: [Float], sampleRate: Double) async throws(AEError) -> AEStereoUpmixResult {
        try await spatial.spatializeStereo(left: left, right: right, sampleRate: sampleRate)
    }
}

// MARK: - Studio

/// The interactive multi-stem workstation.
///
/// Owns one `MultiStemSyncMixer`; the host must load stems through this type rather than building a
/// second mixer. Native stems are used exactly as delivered; estimated stems stay labelled.
public actor AEStudioController {
    private var mixer: MultiStemSyncMixer?
    private let presetStore: AEMixPresetStore?
    public private(set) var sampleRate: Double

    public init(presetDirectory: URL? = nil) {
        if let presetDirectory {
            presetStore = AEMixPresetStore(directory: presetDirectory)
        } else {
            presetStore = nil
        }
        sampleRate = 48_000
    }

    public var hasStems: Bool { mixer != nil }

    /// Loads stems. Mix settings reset to unity; native origin is preserved per stem.
    public func load(stems: [AEStudioStem], sampleRate: Double) throws(AEError) {
        mixer = try MultiStemSyncMixer(stems: stems, sampleRate: sampleRate)
        self.sampleRate = sampleRate
    }

    public func settings() -> [AEStemMixSettings] {
        guard let mixer else { return [] }
        return mixer.stems.compactMap { mixer.settings(for: $0.id) }
    }

    public func setSettings(_ settings: [AEStemMixSettings]) throws(AEError) {
        guard let mixer else {
            throw AEError(code: .invalidState, message: "No stems are loaded.")
        }
        for setting in settings {
            try mixer.setSettings(setting)
        }
    }

    /// Renders the next block of the mix.
    public func render(frames: Int) throws(AEError) -> AEFloatPCM {
        guard let mixer else {
            throw AEError(code: .invalidState, message: "No stems are loaded.")
        }
        let planes = try mixer.render(frames: frames)
        let format = AEAudioFormat(
            sampleRate: sampleRate,
            sampleFormat: .float32,
            channelLayout: .discrete(count: planes.count),
            codec: "F32"
        )
        return AEFloatPCM(format: format, channels: planes.map { $0.map(Float.init) })
    }

    public func seek(seconds: Double) throws(AEError) {
        guard let mixer else {
            throw AEError(code: .invalidState, message: "No stems are loaded.")
        }
        try mixer.seek(toFrame: Int((max(0, seconds) * sampleRate).rounded()))
    }

    public func resetMix() {
        mixer?.resetMix()
    }

    public func savePreset(name: String, contentFingerprint: String) async throws(AEError) {
        guard let presetStore else {
            throw AEError(code: .capabilityUnavailable, message: "No preset directory is configured.")
        }
        let preset = AEMixPreset(name: name, contentFingerprint: contentFingerprint, stems: settings())
        try await presetStore.save(preset)
    }

    public func presets(for contentFingerprint: String) async throws(AEError) -> [AEMixPreset] {
        guard let presetStore else { return [] }
        return try await presetStore.presets(for: contentFingerprint)
    }

    /// Builds the single separation orchestrator. Native stems always win over estimated ones.
    public func makeSeparationOrchestrator(
        provider: (any AESourceSeparatorProvider)? = nil
    ) -> AEUnifiedSeparationOrchestrator {
        AEUnifiedSeparationOrchestrator(provider: provider)
    }

    /// Applies pitch/time practice processing to a buffer.
    ///
    /// Formant preservation is a post-WSOLA spectral-envelope correction in this implementation;
    /// it keeps the vocal tract envelope in place without claiming phase-vocoder resynthesis.
    public nonisolated func practice(
        _ pcm: AEFloatPCM,
        semitones: Double,
        speed: Double,
        formantPreservation: Bool
    ) throws(AEError) -> AEFloatPCM {
        let controller = try AEPitchTempoController(
            sampleRate: pcm.format.sampleRate,
            channelCount: pcm.channelCount,
            configuration: AEPitchTempoConfiguration(
                speed: speed,
                semitones: semitones,
                formantPreservation: formantPreservation
            )
        )
        return try controller.process(pcm)
    }
}
