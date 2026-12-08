import Foundation

import AECodec
import AEHardware
import AEPlayback

public extension AudioExperience {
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

    func signalPath() async -> AESignalPathReport {
        await playback.signalPath(route: await hardware.currentRoute())
    }

    var signalPathStream: AsyncStream<AESignalPathReport> { playback.signalPathStream }
    var telemetryStream: AsyncStream<AERealtimeTelemetry> { playback.telemetryStream }

    func verifyOriginalAudio() async throws(AEError) -> AEOriginalAudioRenderResult {
        try await playback.host.verifyOriginalAudioNull()
    }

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
