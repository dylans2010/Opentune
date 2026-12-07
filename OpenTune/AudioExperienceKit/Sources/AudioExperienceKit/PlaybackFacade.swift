import Foundation

import AECodec
import AEHardware
import AEPlayback

public extension AudioExperience {

    /// Decodes a local file and starts playback through the single unified host.
    ///
    /// Playback starts as soon as the first buffer is decoded; analysis never blocks it.
    func playFile(
        at url: URL,
        track: AETrackDescriptor,
        mode: AEProcessingMode? = nil
    ) async throws(AEError) {
        let decoded = try await converter.decode(url)
        let loaded = AELoadedAudio(
            pcm: decoded.pcm,
            provenance: decoded.provenance,
            track: track,
            decoderName: decoded.provenance.sourceCodec == "AELC" ? "AELC v1" : "\(decoded.kind.displayName) PCM decoder"
        )
        if let mode { try await playback.setProcessingMode(mode) }
        try await playback.loadAndPlay(loaded)
        setPlaybackSampleRate(decoded.format.sampleRate)
        await hostBridge.nowPlayingDidChange(track)
        let path = await playback.signalPath(route: await hardware.currentRoute())
        await hostBridge.signalPathDidChange(path)
        await diagnostics.record(
            level: .info,
            subsystem: "playback",
            message: "Playback started.",
            fields: ["codec": decoded.provenance.sourceCodec, "fidelity": path.fidelity.rawValue]
        )
    }

    /// Loads a buffer the host already produced (for example from a stream).
    func play(_ audio: AELoadedAudio, mode: AEProcessingMode? = nil) async throws(AEError) {
        if let mode { try await playback.setProcessingMode(mode) }
        try await playback.loadAndPlay(audio)
        setPlaybackSampleRate(audio.pcm.format.sampleRate)
        await hostBridge.nowPlayingDidChange(audio.track)
    }

    func pause() async { await playback.pause() }
    func resume() async throws(AEError) { try await playback.play() }
    func stop() async { await playback.stop() }

    func seek(seconds: Double) async throws(AEError) {
        let rate = playbackSampleRate()
        try await playback.seek(toFrame: Int64((max(0, seconds) * rate).rounded()))
    }

    /// The live signal path, using the current hardware route when available.
    func signalPath() async -> AESignalPathReport {
        await playback.signalPath(route: await hardware.currentRoute())
    }

    var signalPathStream: AsyncStream<AESignalPathReport> { playback.signalPathStream }
    var telemetryStream: AsyncStream<AERealtimeTelemetry> { playback.telemetryStream }

    /// Verifies the Original Audio guarantee on the loaded buffer: decoded PCM must equal output PCM.
    func verifyOriginalAudio() async throws(AEError) -> AEOriginalAudioRenderResult {
        try await playback.host.verifyOriginalAudioNull()
    }

    /// Applies an EBU R128 / BS.1770 loudness-matched gain without compressing dynamics.
    func applyLoudnessMatch(trackLUFS: Double, truePeakDBTP: Double) async throws(AEError) {
        var dsp = configuration.dspConfiguration
        dsp.loudnessMode = .track
        dsp.targetLUFS = configuration.quality.targetLUFS
        dsp.preampDB = min(
            configuration.quality.targetLUFS - trackLUFS,
            configuration.dspConfiguration.limiter.ceilingDBTP - truePeakDBTP
        )
        try await playback.applyConfiguration(dsp)
    }
}
