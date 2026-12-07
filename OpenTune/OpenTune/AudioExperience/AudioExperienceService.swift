import AVFoundation
import Combine
import CryptoKit
import Foundation
import SwiftUI
import AudioExperienceKit
import AEFoundation
import AEIntelligence
import AEOptimization
import AEUI
import OpenTuneCore

/// Bridges OpenTune's library and player to the Audio Experience SDK.
///
/// Exactly one SDK instance exists for the process. The service starts it only when the
/// `com.OpenTune.AudioExperienceService.isEnabled` flag is on, and every state it publishes comes
/// from a real analysed recording — there are no placeholders or canned profiles.
///
/// The service is the only seam the app needs: it watches the library and the player itself.
/// Every downloaded or imported song is analysed and optimised in the background, and the profile
/// for the current track is translated into the app's own effects chain as soon as it verifies.
@MainActor
final class AudioExperienceService: ObservableObject {
    static let shared = AudioExperienceService()

    @Published private(set) var sdk: AudioExperience?
    @Published private(set) var optimizationStates: [String: AEOptimizationState] = [:]
    @Published private(set) var analysisSummaries: [String: String] = [:]
    @Published private(set) var signalPath: AESignalPathReport?
    @Published private(set) var startFailure: String?
    @Published private(set) var processedSongCount = 0
    @Published private(set) var localSongCount = 0

    let settingsModel: AudioExperienceSettingsModel

    private var didStart = false
    private var cancellables: Set<AnyCancellable> = []
    private var pending: Set<String> = []
    private var attempted: Set<String> = []
    private var profiles: [String: CachedProfile] = [:]
    private let bridge = AudioExperienceHostBridge()

    private var libraryScanTask: Task<Void, Never>?
    private var currentProfileTask: Task<Void, Never>?
    private var attachTask: Task<Void, Never>?

    /// The user's own effects, captured before any Audio Experience profile is applied so leaving
    /// the feature (or playing a song the SDK cannot decode) restores exactly what they had.
    private var baselineEffects: AudioEffectsProfile?
    private var appliedSongID: String?

    private struct CachedProfile: Codable, Sendable {
        var profile: AEOptimizationProfile
        var fileBytes: Int64
        var modifiedAt: Date

        func matches(_ url: URL) -> Bool {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = values.fileSize, let modified = values.contentModificationDate else {
                return false
            }
            return Int64(size) == fileBytes && abs(modified.timeIntervalSince(modifiedAt)) < 0.5
        }
    }

    private init() {
        let configurationURL = Self.storageRoot.appendingPathComponent("configuration.json")
        let model = AudioExperienceSettingsModel(
            configuration: .default,
            store: AEConfigurationStore(url: configurationURL),
            platform: .current,
            isSDKAvailable: false
        )
        settingsModel = model
        bridge.service = self

        model.onConfigurationChanged = { [weak self] configuration in
            Task { @MainActor in
                guard let self, let sdk = self.sdk else { return }
                try? await sdk.applyConfiguration(configuration)
                self.refreshProfilesForNewConfiguration()
            }
        }
        model.exportDiagnostics = { [weak self] in
            guard let self, let sdk = self.sdk else { return }
            let directory = Self.storageRoot.appendingPathComponent("Diagnostics", isDirectory: true)
            Task { @MainActor in
                do {
                    _ = try await sdk.exportDiagnostics(to: directory)
                    self.settingsModel.lastDiagnosticMessage =
                        "Diagnostics exported to Application Support/OpenTune/AudioExperience/Diagnostics."
                } catch {
                    self.settingsModel.lastDiagnosticMessage = Self.describe(error)
                }
            }
        }
        model.clearDisposableCache = { [weak self] in
            guard let self, let sdk = self.sdk else { return }
            Task { @MainActor in
                do {
                    let removed = try await sdk.clearDisposableAnalysisCache()
                    self.settingsModel.lastDiagnosticMessage =
                        "Removed \(removed) disposable analysis file(s). Originals were not touched."
                } catch {
                    self.settingsModel.lastDiagnosticMessage = Self.describe(error)
                }
            }
        }
    }

    static var storageRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("OpenTune", isDirectory: true)
            .appendingPathComponent("AudioExperience", isDirectory: true)
    }

    private var profileCacheURL: URL { Self.storageRoot.appendingPathComponent("profiles.json") }
    private var baselineURL: URL { Self.storageRoot.appendingPathComponent("baseline-effects.json") }

    // MARK: Lifecycle

    func start() async {
        guard !didStart else { return }
        guard FeatureFlags.isEnabled(FeatureFlags.audioExperienceService) else { return }
        didStart = true
        do {
            try FileManager.default.createDirectory(at: Self.storageRoot, withIntermediateDirectories: true)
            let configuration = settingsModel.configuration
            let instance = try await AudioExperience.initialize(
                configuration: configuration,
                hostBridge: bridge,
                storageRoot: Self.storageRoot
            )
            sdk = instance
            settingsModel.isSDKAvailable = true
            settingsModel.capabilities = await instance.capabilities(for: nil)
            if let report = await instance.storageReport() {
                settingsModel.storage = report
            }
            if let status = await instance.schedulerStatus() {
                settingsModel.optimizationQueuedCount = status.queue.pending
                settingsModel.optimizationFailedCount = status.queue.failed
            }
            loadCachedProfiles()
            await bindSchedulerActions(instance)
            attachToPlayback()
        } catch {
            startFailure = Self.describe(error)
            settingsModel.lastDiagnosticMessage = Self.describe(error)
        }
    }

    private func bindSchedulerActions(_ instance: AudioExperience) async {
        settingsModel.pauseOptimization = { [weak self] in
            Task { await self?.sdk?.pauseOptimization() }
        }
        settingsModel.resumeOptimization = { [weak self] in
            Task { await self?.sdk?.resumeOptimization() }
        }
        settingsModel.retryOptimization = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                self.attempted.removeAll()
                self.scheduleLibraryScan(immediate: true)
                _ = await self.sdk?.runSchedulerPass()
            }
        }
        settingsModel.refreshAnalysis = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.attempted.removeAll()
                self.scheduleLibraryScan(immediate: true)
                self.handleCurrentSongChange()
            }
        }
    }

    private func attachToPlayback() {
        guard let player = AppPlaybackBridge.shared.player else {
            // The app registers its player in `OpenTuneApp.init`; a later registration is picked up
            // by this short retry instead of requiring a second code path in the app.
            attachTask?.cancel()
            attachTask = Task { [weak self] in
                for _ in 0..<40 {
                    try? await Task.sleep(for: .milliseconds(250))
                    guard !Task.isCancelled else { return }
                    if AppPlaybackBridge.shared.player != nil {
                        self?.attachToPlayback()
                        return
                    }
                }
            }
            return
        }

        baselineEffects = loadBaseline() ?? player.audioEffects
        if let baseline = baselineEffects, player.audioEffects != baseline {
            player.applySavedEffectsProfile(baseline)
        }

        cancellables.removeAll()
        player.$queueState
            .map { $0.current?.videoId }
            .removeDuplicates()
            .sink { [weak self] _ in
                Task { @MainActor in self?.handleCurrentSongChange() }
            }
            .store(in: &cancellables)

        if let library = AppPlaybackBridge.shared.library {
            library.$downloads
                .dropFirst()
                .sink { [weak self] _ in
                    Task { @MainActor in self?.scheduleLibraryScan(immediate: false) }
                }
                .store(in: &cancellables)
            library.$importedTracks
                .dropFirst()
                .sink { [weak self] _ in
                    Task { @MainActor in self?.scheduleLibraryScan(immediate: false) }
                }
                .store(in: &cancellables)
        }

        handleCurrentSongChange()
        scheduleLibraryScan(immediate: true)
    }

    // MARK: Per-track analysis

    /// Analyses and optimises one local file and applies its verified profile when it is playing.
    func optimizeDownloadedTrackIfAvailable(_ song: Song?) async {
        guard let song, let url = localURL(for: song) else { return }
        guard let profile = await ensureProfile(for: song, url: url) else { return }
        apply(profile, to: song)
    }

    func analyzeCurrentTrack(_ song: Song) async {
        await optimizeDownloadedTrackIfAvailable(song)
    }

    func state(for song: Song) -> AEOptimizationState? {
        optimizationStates[song.videoId]
    }

    func summary(for song: Song) -> String? {
        analysisSummaries[song.videoId]
    }

    private func handleCurrentSongChange() {
        currentProfileTask?.cancel()
        guard FeatureFlags.isEnabled(FeatureFlags.audioExperienceService) else {
            restoreBaseline()
            return
        }
        guard let player = AppPlaybackBridge.shared.player, let song = player.current else {
            restoreBaseline()
            return
        }
        guard let url = localURL(for: song) else {
            // The SDK decodes local media only; a stream that was never downloaded is left to the
            // app's own chain instead of pretending a profile exists.
            restoreBaseline()
            return
        }

        if let cached = cachedProfile(for: song, url: url) {
            apply(cached.profile, to: song)
            return
        }

        restoreBaseline()
        currentProfileTask = Task { [weak self] in
            guard let self else { return }
            guard let profile = await self.ensureProfile(for: song, url: url) else { return }
            guard !Task.isCancelled else { return }
            self.apply(profile, to: song)
        }
    }

    private func ensureProfile(for song: Song, url: URL) async -> AEOptimizationProfile? {
        if let cached = cachedProfile(for: song, url: url) {
            return cached.profile
        }
        guard let sdk else { return nil }
        guard pending.insert(song.videoId).inserted else { return nil }
        defer { pending.remove(song.videoId) }
        attempted.insert(song.videoId)

        do {
            optimizationStates[song.videoId] = .analyzing
            let analysis = try await analyzeSource(sdk: sdk, url: url)
            optimizationStates[song.videoId] = .optimizing
            let track = AETrackDescriptor(
                id: song.videoId,
                title: song.title,
                artist: song.artist,
                album: song.albumName ?? "",
                durationSeconds: analysis.duration,
                sourceURL: url,
                provenance: analysis.provenance
            )
            let profile = try await sdk.optimize(track: track, intelligence: analysis.intelligence)
            optimizationStates[song.videoId] = profile.verification.state
            if profile.isVerified {
                cache(profile, for: url)
                if let metrics = analysis.intelligence.loudness {
                    var parts = [
                        String(format: "%.1f LUFS", metrics.integratedLUFS),
                        String(format: "%.1f dBTP", metrics.truePeakDBTP),
                    ]
                    if let loudness = profile.loudness { parts.append(loudness.summary) }
                    analysisSummaries[song.videoId] = parts.joined(separator: " · ")
                }
                settingsModel.optimizationState = profile.verification.state
            }
            return profile
        } catch {
            let message = Self.describe(error)
            optimizationStates[song.videoId] = .failed(reason: message)
            settingsModel.lastDiagnosticMessage = message
            return nil
        }
    }

    private struct SourceAnalysis {
        var intelligence: AEMusicalIntelligence
        var provenance: AESourceProvenance
        var duration: Double
    }

    /// Prefers the SDK's native decoder; falls back to AVFoundation for codecs the SDK does not
    /// decode itself (AAC in `.m4a`, Opus, and other platform-supported compressed files).
    ///
    /// The fallback is a real decode of the same file. Its provenance reports the codec, bit depth,
    /// channel count, measured bitrate and a SHA-256 of the encoded bytes, so a lossy source stays
    /// marked lossy and verification gates see real evidence.
    private func analyzeSource(sdk: AudioExperience, url: URL) async throws(AEError) -> SourceAnalysis {
        do {
            let report = try await sdk.inspectSource(at: url)
            if let provenance = report.provenance {
                let intelligence = try await sdk.analyzeFile(
                    at: url,
                    includeWaveform: false,
                    includeFingerprint: false
                )
                return SourceAnalysis(
                    intelligence: intelligence,
                    provenance: provenance,
                    duration: report.durationSeconds
                )
            }
        } catch {
            // Fall through to the platform decoder below.
        }

        // A whole-file decode blocks for seconds on a large track, so it never
        // runs on the main actor.
        let decoded = try await Self.decodeOffMain(url).get()
        let intelligence = try await sdk.intelligence.analyze(
            pcm: decoded.pcm,
            includeStructure: true,
            includeWaveform: false,
            includeFingerprint: false
        )
        return SourceAnalysis(
            intelligence: intelligence,
            provenance: decoded.provenance,
            duration: decoded.duration
        )
    }

    private struct LocalDecode: Sendable {
        var pcm: AEFloatPCM
        var provenance: AESourceProvenance
        var duration: Double
    }

    /// Runs the synchronous AVFoundation decode on a background queue. The
    /// main actor must never wait for a whole-file read.
    private nonisolated static func decodeOffMain(_ url: URL) async -> Result<LocalDecode, AEError> {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                do {
                    continuation.resume(returning: .success(try decodeWithAVFoundation(url)))
                } catch {
                    continuation.resume(returning: .failure(error as? AEError ?? .io("AVFoundation could not decode the file.", url: url)))
                }
            }
        }
    }

    private nonisolated static func decodeWithAVFoundation(_ url: URL) throws(AEError) -> LocalDecode {
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        } catch {
            throw .io("AVFoundation could not open the file.", url: url)
        }

        let processing = file.processingFormat
        let channelCount = Int(processing.channelCount)
        guard channelCount > 0, processing.sampleRate >= 8_000 else {
            throw .unsupported("The file has no usable audio format.")
        }

        var channels = [[Float]](repeating: [], count: channelCount)
        var remaining = file.length
        let chunk: AVAudioFrameCount = 1 << 20
        while remaining > 0 {
            let frames = AVAudioFrameCount(min(remaining, Int64(chunk)))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: processing, frameCapacity: frames) else {
                throw .unsupported("AVFoundation could not allocate a decode buffer.")
            }
            do {
                try file.read(into: buffer, frameCount: frames)
            } catch {
                throw .io("AVFoundation failed while decoding the file.", url: url)
            }
            guard buffer.frameLength > 0, let data = buffer.floatChannelData else { break }
            for channel in 0..<channelCount {
                channels[channel].append(
                    contentsOf: UnsafeBufferPointer(start: data[channel], count: Int(buffer.frameLength))
                )
            }
            remaining -= Int64(buffer.frameLength)
        }

        let frameCount = channels.first?.count ?? 0
        guard frameCount > 0 else {
            throw .unsupported("AVFoundation decoded no audio frames.")
        }

        let format = AEAudioFormat(
            sampleRate: processing.sampleRate,
            sampleFormat: .float32,
            channelLayout: .discrete(count: channelCount),
            codec: "F32"
        )
        let pcm = AEFloatPCM(format: format, channels: channels)

        let stream = file.fileFormat.streamDescription.pointee
        let fourCC = Self.fourCharacterCode(stream.mFormatID)
        let extensionName = url.pathExtension.lowercased()
        let codec = fourCC.isEmpty
            ? (extensionName == "m4a" ? "AAC" : extensionName.uppercased())
            : fourCC
        let losslessCodecs = ["lpcm", "alac", "flac"]
        let isLossy = !losslessCodecs.contains(codec.lowercased())
        let duration = Double(frameCount) / processing.sampleRate
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let bitrate = duration > 0 && bytes > 0
            ? Int((Double(bytes) * 8 / duration / 1_000).rounded())
            : nil

        var notes: [String] = []
        if isLossy {
            notes.append("Lossy source: decoding is bit-exact to the encoded file, not to a master.")
            notes.append("Bit depth is not applicable to this lossy codec.")
        }

        let provenance = AESourceProvenance(
            sourceContainer: extensionName.isEmpty ? "unknown" : extensionName,
            sourceCodec: codec.isEmpty ? "unknown" : codec,
            bitrateKbps: bitrate,
            sampleRate: processing.sampleRate,
            bitDepth: Int(stream.mBitsPerChannel),
            channelCount: channelCount,
            channelLayout: channelCount == 2 ? "stereo" : nil,
            encodedBy: nil,
            sourceDigest: Self.fileDigest(url),
            isLossyOrigin: isLossy,
            isNativeContainer: false,
            stemsAreEstimated: false,
            objectsAreEstimated: false,
            reencoded: false,
            notes: notes
        )
        return LocalDecode(pcm: pcm, provenance: provenance, duration: duration)
    }

    private nonisolated static func fourCharacterCode(_ value: AudioFormatID) -> String {
        var bytes = [
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF),
        ]
        while bytes.last == 0 { bytes.removeLast() }
        while bytes.last == 0x20 { bytes.removeLast() }
        return String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? ""
    }

    private nonisolated static func fileDigest(_ url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            guard let data = try? handle.read(upToCount: 1 << 20), !data.isEmpty else { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Library-wide automation

    private func scheduleLibraryScan(immediate: Bool) {
        libraryScanTask?.cancel()
        libraryScanTask = Task(priority: .utility) { [weak self] in
            // Analysis decodes local files: it waits until the app has finished
            // launching, and yields entirely while the device is constrained.
            try? await Task.sleep(for: immediate ? .seconds(3) : .seconds(5))
            guard !Task.isCancelled else { return }
            guard await BackgroundWorkCoordinator.shared.shouldAllowAutomaticPrefetch() else { return }
            await self?.scanLocalLibrary()
        }
    }

    /// Walks every downloaded and imported song once per session, so no per-song action is needed.
    private func scanLocalLibrary() async {
        guard FeatureFlags.isEnabled(FeatureFlags.audioExperienceService) else { return }
        guard let library = AppPlaybackBridge.shared.library else { return }
        let songs = localSongs(in: library)
        localSongCount = songs.count
        for song in songs {
            guard !Task.isCancelled else { return }
            if let url = localURL(for: song), cachedProfile(for: song, url: url) != nil { continue }
            if attempted.contains(song.videoId) { continue }
            guard let url = localURL(for: song) else { continue }
            _ = await ensureProfile(for: song, url: url)
            processedSongCount = profiles.count
            await Task.yield()
        }
        processedSongCount = profiles.count
        handleCurrentSongChange()
    }

    private func localSongs(in library: Library) -> [Song] {
        let sources = library.offlineSources
        var songs = sources.downloads.map(\.song)
        songs.append(contentsOf: sources.imported)
        var seen: Set<String> = []
        return songs.filter { seen.insert($0.videoId).inserted }
    }

    private func localURL(for song: Song) -> URL? {
        guard let library = AppPlaybackBridge.shared.library else { return nil }
        let sources = library.offlineSources
        if let download = sources.downloads.first(where: { $0.song.videoId == song.videoId }) {
            let url = sources.downloadsFolder.appendingPathComponent(download.fileName)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        guard let fileName = song.localFileName else { return nil }
        for folder in [sources.importedFolder, sources.downloadsFolder] {
            let url = folder.appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    // MARK: Applying profiles

    /// Translates the SDK's verified plan into the app's own 10-band chain and applies it now.
    ///
    /// The SDK's parametric bands are evaluated at each of the app's fixed band centres, so the
    /// curve is the SDK plan sampled on the host chain rather than an invented preset. A loudness
    /// gain is only carried here when the app's own loudness normaliser is off, so gain is never
    /// applied twice.
    private func apply(_ profile: AEOptimizationProfile, to song: Song) {
        guard profile.isVerified, profile.verification.state == .optimized else { return }
        guard let player = AppPlaybackBridge.shared.player, player.current?.videoId == song.videoId else { return }
        guard let baseline = baselineEffects else { return }
        let effects = Self.effectsProfile(
            from: profile,
            baseline: baseline,
            appOwnsLoudness: player.loudness.isEnabled
        )
        guard effects != player.audioEffects else {
            appliedSongID = song.videoId
            return
        }
        player.applySavedEffectsProfile(effects)
        appliedSongID = song.videoId
    }

    private func restoreBaseline() {
        guard let player = AppPlaybackBridge.shared.player else { return }
        if appliedSongID == nil {
            baselineEffects = player.audioEffects
            persistBaseline(player.audioEffects)
            return
        }
        appliedSongID = nil
        if let baseline = baselineEffects, player.audioEffects != baseline {
            player.applySavedEffectsProfile(baseline)
        }
    }

    static func effectsProfile(
        from profile: AEOptimizationProfile,
        baseline: AudioEffectsProfile,
        appOwnsLoudness: Bool
    ) -> AudioEffectsProfile {
        var effects = baseline
        effects.id = "ae-\(profile.trackID)"
        effects.name = "Audio Experience"
        effects.preampDb = 0
        effects.bassDb = 0
        effects.trebleDb = 0
        effects.vocalPresenceDb = 0

        var bands = [Float](repeating: 0, count: AudioEffectsProfile.bandCount)
        var gainDB = 0.0
        var compression: Float = 0
        var hasEQ = false

        for step in profile.steps {
            switch step.kind {
            case .loudnessGain:
                if !appOwnsLoudness { gainDB += step.gainDB }
            case .parametricEQ:
                // Dynamic-EQ steps repeat a subset of the parametric bands; counting both would
                // apply their gain twice. The host chain has no program-dependent EQ, so the
                // static curve is taken once from the parametric step.
                for band in step.eqBands where band.isEnabled {
                    guard band.gainDB != 0 else { continue }
                    hasEQ = true
                    for (index, frequency) in AudioEffectsProfile.bandFrequencies.enumerated() {
                        bands[index] += Float(Self.bandGain(band, at: Double(frequency)))
                    }
                }
            case .compressor:
                let amount = (step.compressor.ratio - 1) / 4
                compression = max(compression, Float(min(1, max(0, amount))))
            default:
                break
            }
        }

        effects.equalizerEnabled = hasEQ
        effects.bands = bands.map { min(AudioEffectsProfile.bandGainRange.upperBound,
                                        max(AudioEffectsProfile.bandGainRange.lowerBound, $0)) }
        effects.outputGainDb = Float(min(Double(AudioEffectsProfile.outputGainRange.upperBound),
                                         max(Double(AudioEffectsProfile.outputGainRange.lowerBound), gainDB)))
        effects.compression = compression
        effects.clippingProtection = true
        return effects.clamped()
    }

    /// Gain of one SDK band at a host band centre, in dB.
    private static func bandGain(_ band: AEEQBand, at frequency: Double) -> Double {
        let centre = max(20, band.frequency)
        let ratio = max(0.01, frequency / centre)
        switch band.type {
        case .peaking, .notch:
            let width = max(0.15, 1 / max(0.2, band.q))
            let distance = log2(ratio) / width
            return band.gainDB * exp(-0.5 * distance * distance)
        case .lowShelf:
            return band.gainDB / (1 + exp(4 * log2(ratio)))
        case .highShelf:
            return band.gainDB / (1 + exp(-4 * log2(ratio)))
        case .tiltShelf:
            return band.gainDB * tanh(-log2(ratio))
        case .highPass:
            return ratio < 1 ? band.gainDB : 0
        case .lowPass:
            return ratio > 1 ? band.gainDB : 0
        case .allPass:
            return 0
        }
    }

    // MARK: Profile cache

    private func loadCachedProfiles() {
        guard let data = try? Data(contentsOf: profileCacheURL),
              let decoded = try? JSONDecoder().decode([String: CachedProfile].self, from: data) else {
            return
        }
        profiles = decoded.filter { $0.value.profile.isVerified }
        processedSongCount = profiles.count
    }

    private func cache(_ profile: AEOptimizationProfile, for url: URL) {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize, let modified = values.contentModificationDate else {
            return
        }
        profiles[profile.trackID] = CachedProfile(
            profile: profile,
            fileBytes: Int64(size),
            modifiedAt: modified
        )
        processedSongCount = profiles.count
        persistProfiles()
    }

    private func cachedProfile(for song: Song, url: URL) -> CachedProfile? {
        guard let entry = profiles[song.videoId], entry.profile.isVerified, entry.matches(url) else {
            return nil
        }
        return entry
    }

    private func persistProfiles() {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        try? data.write(to: profileCacheURL, options: .atomic)
    }

    private func loadBaseline() -> AudioEffectsProfile? {
        guard let data = try? Data(contentsOf: baselineURL) else { return nil }
        return try? JSONDecoder().decode(AudioEffectsProfile.self, from: data)
    }

    private func persistBaseline(_ profile: AudioEffectsProfile) {
        guard let data = try? JSONEncoder().encode(profile) else { return }
        try? data.write(to: baselineURL, options: .atomic)
    }

    private func refreshProfilesForNewConfiguration() {
        profiles.removeAll()
        attempted.removeAll()
        persistProfiles()
        scheduleLibraryScan(immediate: true)
        handleCurrentSongChange()
    }

    private static func describe(_ error: any Error) -> String {
        (error as? AEError)?.message ?? error.localizedDescription
    }
}

/// Forwards SDK callbacks onto the main-actor service.
final class AudioExperienceHostBridge: AEHostBridge, @unchecked Sendable {
    weak var service: AudioExperienceService?

    func signalPathDidChange(_ report: AESignalPathReport) async {
        await MainActor.run {
            service?.setSignalPath(report)
        }
    }

    func optimizationStateDidChange(trackID: String, state: AEOptimizationState) async {
        await MainActor.run {
            service?.setOptimizationState(state, for: trackID)
        }
    }
}

extension AudioExperienceService {
    fileprivate func setSignalPath(_ report: AESignalPathReport) {
        signalPath = report
        settingsModel.signalPath = report
    }

    fileprivate func setOptimizationState(_ state: AEOptimizationState, for trackID: String) {
        optimizationStates[trackID] = state
    }
}

/// Snapshot of the currently playing song for services without a player reference.
/// The player publishes its current song here so the settings page can refresh analysis.
@MainActor
enum NowPlayingSnapshot {
    static var current: Song?
}

/// The verified badge plus its signal-path sheet. Renders nothing until a real profile verifies.
struct AudioExperienceBadge: View {
    let song: Song
    @ObservedObject private var service = AudioExperienceService.shared
    @State private var showsSignalPath = false

    var body: some View {
        Group {
            if let state = service.state(for: song), AESupportedLabelGate.isVisible(state) {
                AESupportedLabelUI(state: state, style: .compact) {
                    showsSignalPath = true
                }
            }
        }
        .task(id: song.videoId) {
            await service.optimizeDownloadedTrackIfAvailable(song)
        }
        .sheet(isPresented: $showsSignalPath) {
            if let report = service.signalPath {
                AESignalPathSheet(report: report, analysisSummary: service.summary(for: song))
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "waveform.slash")
                        .font(.largeTitle)
                    Text("No verified signal path is available for this track yet.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                .padding(24)
            }
        }
    }
}

/// Settings entry registered at the root of `RoutedStack`.
struct AudioExperienceSettingsScreen: View {
    @ObservedObject private var service = AudioExperienceService.shared

    var body: some View {
        AudioExperienceSettingsView(model: service.settingsModel)
    }
}
