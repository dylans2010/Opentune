import AVFoundation
import Combine
import Foundation
import OpenTuneCore

extension DJVoiceFeedback {
    typealias Kind = DJVoiceFeedbackAction
}

@MainActor
final class DJVoicePlaybackCoordinator: ObservableObject {
    static let shared = DJVoicePlaybackCoordinator()

    static var voiceModelOptedIn: Bool {
        UserDefaults.standard.bool(forKey: "djvoice.useVoiceModel")
    }

    static var isVoiceEnabled: Bool { DJVoiceSettings.voiceEnabled }

    @Published private(set) var voiceState: DJVoiceState = .idle
    @Published private(set) var speakingLevel: Float = 0
    @Published private(set) var isMuted = false
    @Published private(set) var currentPreviewText: String?
    @Published private(set) var currentNarrationText: String?
    /// True while session narration owns playback — music is fully paused,
    /// never ducked underneath the voice.
    @Published private(set) var isExclusiveNarration = false

    private weak var player: Player?
    private let processor = DJVoiceAudioProcessor()

    private var generation = 0
    private var generationTask: Task<Void, Never>?
    private var placementTask: Task<Void, Never>?
    private var monitorTask: Task<Void, Never>?

    private var speechPlayer: AVAudioPlayer?
    private var activeKind: SpeechKind?
    private var speechPaused = false
    private var interruptedSpeech = false
    private var pausedMusicForSpeech = false
    private var musicResumeObserver: AnyCancellable?

    private var isSessionActive = false
    private var segmentsDriven = false
    private var lastMode: DJListeningMode = .forYou
    private var sessionStartedAt: Date?
    private var lastSpokenAt: Date?
    private var lastSkipAt: Date?
    private var lastSpokenScript: String?
    private var spokenSongIds: Set<String> = []
    private var skippedSongIds: Set<String> = []
    private var lastQueueSignature = ""
    private var speechRequestedAt: Date?
    private var lastPreview: ReadySpeech?
    private var batchAnnouncementPending = false
    private var sessionOverlay = DJVoiceSessionOverlay()

    private var effectiveProfile: DJVoiceProfile {
        sessionOverlay.applying(to: DJVoiceProfileManager.shared.activeProfile)
    }
    private var activeGenerationKind: SpeechKind?
    private var profileObserver: AnyCancellable?
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?

    private enum SpeechKind: Equatable {
        case greeting
        case summary
        case commentary
        case batchTransition
        case segmentIntro
        case preview
    }

    private struct ReadySpeech {
        var audio: DJVoiceAudio
        var processed: DJVoiceProcessedAudio
        var text: String
        var targetSongId: String?
        var kind: SpeechKind
    }

    private init() {
        profileObserver = DJVoiceProfileManager.shared.$activeProfile
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleProfileChanged()
                }
            }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let userInfo = note.userInfo
            let type = (userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            let options = AVAudioSession.InterruptionOptions(
                rawValue: userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            Task { @MainActor [weak self] in
                self?.handleInterruption(type: type, options: options)
            }
        }
        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                .flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            Task { @MainActor [weak self] in
                self?.handleRouteChange(reason: reason)
            }
        }
    }

    func attach(player: Player) {
        self.player = player
    }

    func sessionStarted(mode: DJListeningMode, segmentsDriven: Bool = false) {
        lastMode = mode
        isSessionActive = true
        self.segmentsDriven = segmentsDriven
        batchAnnouncementPending = false
        sessionStartedAt = Date()
        spokenSongIds.removeAll()
        skippedSongIds.removeAll()
        lastQueueSignature = ""
        lastSpokenAt = nil
        lastSkipAt = nil
        lastSpokenScript = nil
        sessionOverlay = DJVoiceSessionOverlay()
        let token = nextGeneration()
        guard !segmentsDriven else { return }
        guard !isMuted else { return }
        let profile = effectiveProfile
        guard profile.commentaryFrequency != .off, profile.sessionGreeting else { return }
        activeGenerationKind = .greeting
        generationTask = Task { [weak self] in
            guard let self else { return }
            defer { self.activeGenerationKind = nil }
            await self.generateSpeech(
                context: .sessionIntro, target: nil, pick: nil, current: self.player?.current,
                memory: MusicMemoryManager.shared.snapshot, mode: mode,
                generation: token, kind: .greeting
            )
        }
    }

    func sessionEnded() {
        let wasActive = isSessionActive
        isSessionActive = false
        segmentsDriven = false
        batchAnnouncementPending = false
        stopSpeechAndRestore()
        _ = nextGeneration()
        guard wasActive, !isMuted else { return }
        let profile = effectiveProfile
        guard profile.commentaryFrequency != .off, profile.sessionSummary else { return }
        let token = nextGeneration()
        let mode = lastMode
        activeGenerationKind = .summary
        generationTask = Task { [weak self] in
            guard let self else { return }
            defer { self.activeGenerationKind = nil }
            await self.generateSpeech(
                context: .sessionSummary, target: nil, pick: nil, current: nil,
                memory: MusicMemoryManager.shared.snapshot, mode: mode,
                generation: token, kind: .summary
            )
        }
    }

    func upcomingSongsChanged(
        current: Song?,
        upcoming: [Song],
        picks: [String: DJPick],
        memory: MusicMemorySnapshot,
        mode: DJListeningMode
    ) {
        lastMode = mode
        let signature = ([current?.videoId].compactMap { $0 } + upcoming.map(\.videoId)).joined(separator: ",")
        guard signature != lastQueueSignature else { return }
        lastQueueSignature = signature
        guard !segmentsDriven else { return }
        guard isSessionActive, !isMuted, let target = upcoming.first else { return }
        guard !batchAnnouncementPending else { return }
        guard activeGenerationKind != .greeting, activeGenerationKind != .summary else { return }
        guard !spokenSongIds.contains(target.videoId), !skippedSongIds.contains(target.videoId) else { return }
        let pick = picks[target.videoId]
        let token = nextGeneration()
        generationTask = Task { [weak self] in
            guard let self else { return }
            let context = self.contextFor(target: target, pick: pick, current: current, memory: memory, mode: mode)
            guard self.commentaryWarranted(target: target) else { return }
            await self.generateSpeech(
                context: context, target: target, pick: pick, current: current,
                memory: memory, mode: mode, generation: token, kind: .commentary
            )
        }
    }

    func announceBatchTransition(
        from current: Song,
        to target: Song,
        pick: DJPick?,
        memory: MusicMemorySnapshot,
        mode: DJListeningMode
    ) {
        guard isSessionActive, !isMuted else { return }
        let token = nextGeneration()
        batchAnnouncementPending = true
        activeGenerationKind = .batchTransition
        generationTask = Task { [weak self] in
            guard let self else { return }
            await self.generateSpeech(
                context: .transition(from: current, to: target), target: target, pick: pick,
                current: current, memory: memory, mode: mode,
                generation: token, kind: .batchTransition, mandatoryHandoff: true
            )
        }
    }

    func songSkipped() {
        lastSkipAt = Date()
        if let current = player?.current { skippedSongIds.insert(current.videoId) }
        stopSpeechAndRestore()
        _ = nextGeneration()
    }

    @discardableResult
    func speakSegmentText(_ text: String, targetSongId: String?, isOpening: Bool = false) -> Bool {
        guard isSessionActive, !isMuted else { return false }
        let profile = effectiveProfile
        guard profile.commentaryFrequency != .off else { return false }
        if isOpening, !profile.sessionGreeting { return false }
        let cleaned = DJSegmentPlanner.sanitizedSpeech(CleanMusicEngine.shared.filterDJAnnouncement(text))
        guard !DJSegmentPlanner.plain(cleaned).isEmpty else { return false }
        let kind: SpeechKind = isOpening ? .greeting : .segmentIntro
        let token = nextGeneration()
        activeGenerationKind = kind
        voiceState = .preparing
        generationTask = Task { [weak self] in
            guard let self else { return }
            defer { self.activeGenerationKind = nil }
            await self.generatePrepared(text: cleaned, targetSongId: targetSongId, kind: kind, generation: token)
        }
        return true
    }

    func prepareSegmentText(_ text: String) {
        guard isSessionActive, Self.isVoiceEnabled, !isMuted else { return }
        let profile = effectiveProfile
        guard profile.commentaryFrequency != .off else { return }
        let cleaned = DJSegmentPlanner.sanitizedSpeech(CleanMusicEngine.shared.filterDJAnnouncement(text))
        guard !DJSegmentPlanner.plain(cleaned).isEmpty else { return }
        let request = DJVoiceRequest(
            text: cleaned,
            voiceId: profile.voiceId,
            language: profile.language,
            speechRate: profile.speechRate,
            processingFingerprint: profile.processing.fingerprint(),
            engineKind: Self.requestedEngineKind(for: profile)
        )
        Task { _ = try? await DJVoiceManager.shared.synthesize(request) }
    }

    func preview(text: String) async {
        guard Self.isVoiceEnabled else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isMuted else { return }
        if voiceState == .speaking || voiceState == .paused {
            stopSpeechAndRestore()
            _ = nextGeneration()
        }
        guard canBeginSpeech else { return }
        await AXRecoveryEngine.shared.recordSuccess("speech")
        let token = nextGeneration()
        voiceState = .preparing
        currentPreviewText = trimmed
        guard let ready = await synthesizeAndProcess(
            text: trimmed, targetSongId: nil, generation: token, kind: .preview
        ) else {
            if voiceState == .preparing || voiceState == .generating { voiceState = .failed }
            currentPreviewText = nil
            return
        }
        guard token == generation, !Task.isCancelled else { return }
        lastPreview = ready
        await speak(ready, duckDuration: 0.3, generation: token)
    }

    func playPreviewScenario(_ context: DJVoiceScriptGenerator.Context) async {
        guard Self.isVoiceEnabled else { return }
        guard canBeginSpeech else { return }
        let script = DJVoiceScriptGenerator.previewScript(
            for: context, profile: effectiveProfile, mode: lastMode
        )
        await preview(text: script)
    }

    func stopPreview() {
        guard activeKind == .preview else { return }
        stopSpeechAndRestore()
        currentPreviewText = nil
        _ = nextGeneration()
    }

    func pausePreview() {
        guard activeKind == .preview, voiceState == .speaking, let player = speechPlayer else { return }
        speechPaused = true
        player.pause()
        voiceState = .paused
        speakingLevel = 0
    }

    func resumePreview() {
        guard activeKind == .preview, voiceState == .paused, let player = speechPlayer else { return }
        speechPaused = false
        player.play()
        voiceState = .speaking
        monitorTask = Task { [weak self] in
            guard let self else { return }
            await self.monitorSpeech(player: player)
            if !self.speechPaused { self.finishSpeech() }
        }
    }

    func replayPreview() async {
        guard Self.isVoiceEnabled else { return }
        guard canBeginSpeech else { return }
        guard let ready = lastPreview, !isMuted else { return }
        let token = nextGeneration()
        currentPreviewText = ready.text
        voiceState = .ready
        await speak(ready, duckDuration: 0.3, generation: token)
    }

    private var canBeginSpeech: Bool {
        switch voiceState {
        case .idle, .ready, .failed, .cancelled: return true
        case .preparing, .generating, .speaking, .paused: return false
        }
    }

    func skipCommentary() {
        lastSkipAt = Date()
        stopSpeechAndRestore()
        _ = nextGeneration()
    }

    func setMuted(_ muted: Bool) {
        isMuted = muted
        guard muted else { return }
        stopSpeechAndRestore()
        _ = nextGeneration()
    }

    func applyVoiceFeedback(_ feedback: DJVoiceFeedback.Kind) {
        switch feedback {
        case .skipCommentary:
            mergeSessionOverlay(DJVoiceFeedback.overlay(for: feedback))
            skipCommentary()
        case .muteDJ:
            mergeSessionOverlay(DJVoiceFeedback.overlay(for: feedback))
            setMuted(true)
        case .talkLess, .talkMore, .shorterIntros, .moreDetail, .moreInsights, .lessRepetition:
            let updated = DJVoiceFeedback.applying(feedback, to: DJVoiceProfileManager.shared.activeProfile)
            guard updated != DJVoiceProfileManager.shared.activeProfile else { return }
            DJVoiceProfileManager.shared.updateActiveProfile { $0 = updated }
        }
    }

    private func mergeSessionOverlay(_ overlay: DJVoiceSessionOverlay) {
        sessionOverlay = DJVoiceSessionOverlay(
            frequencyStep: min(1, max(-1, sessionOverlay.frequencyStep + overlay.frequencyStep)),
            lengthStep: min(1, max(-1, sessionOverlay.lengthStep + overlay.lengthStep)),
            extraCategories: sessionOverlay.extraCategories.union(overlay.extraCategories),
            disabledCategories: sessionOverlay.disabledCategories.union(overlay.disabledCategories),
            muted: sessionOverlay.muted || overlay.muted,
            skipNextCommentary: sessionOverlay.skipNextCommentary || overlay.skipNextCommentary
        )
    }

    private func generateSpeech(
        context: DJVoiceScriptGenerator.Context,
        target: Song?,
        pick: DJPick?,
        current: Song?,
        memory: MusicMemorySnapshot,
        mode: DJListeningMode,
        generation: Int,
        kind: SpeechKind,
        mandatoryHandoff: Bool = false
    ) async {
        var placementScheduled = false
        defer {
            if kind == .batchTransition, !placementScheduled, generation == self.generation {
                finishBatchAnnouncement()
            }
        }
        guard Self.isVoiceEnabled else { return }
        if !mandatoryHandoff {
            let canAttempt = await AXRecoveryEngine.shared.canAttempt("speech", policy: AXRecoveryEngine.speechPolicy)
            guard canAttempt else { return }
        }
        guard generation == self.generation, !Task.isCancelled else { return }
        let profile = effectiveProfile
        if voiceState == .idle || voiceState == .failed || voiceState == .ready {
            voiceState = .preparing
        }
        guard let script = DJVoiceScriptGenerator.script(
            for: pick, context: context, profile: profile, memory: memory, mode: mode, now: Date(),
            mandatoryHandoff: mandatoryHandoff
        ), !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if voiceState == .preparing { voiceState = .idle }
            return
        }
        guard generation == self.generation, mandatoryHandoff || script != lastSpokenScript else {
            if voiceState == .preparing { voiceState = .idle }
            return
        }
        guard let ready = await synthesizeAndProcess(
            text: script, targetSongId: target?.videoId, generation: generation, kind: kind
        ) else {
            if voiceState == .preparing { voiceState = .idle }
            return
        }
        guard generation == self.generation, !Task.isCancelled else { return }
        voiceState = .ready
        place(ready, target: target, generation: generation)
        placementScheduled = true
    }

    private func generatePrepared(
        text: String,
        targetSongId: String?,
        kind: SpeechKind,
        generation: Int
    ) async {
        guard Self.isVoiceEnabled else { return }
        let canAttempt = await AXRecoveryEngine.shared.canAttempt("speech", policy: AXRecoveryEngine.speechPolicy)
        guard canAttempt else { return }
        guard generation == self.generation, !Task.isCancelled else { return }
        if voiceState == .idle || voiceState == .failed || voiceState == .ready {
            voiceState = .preparing
        }
        guard generation == self.generation, text != lastSpokenScript else {
            if voiceState == .preparing { voiceState = .idle }
            return
        }
        guard let ready = await synthesizeAndProcess(
            text: text, targetSongId: targetSongId, generation: generation, kind: kind
        ) else {
            if voiceState == .preparing { voiceState = .idle }
            return
        }
        guard generation == self.generation, !Task.isCancelled else { return }
        voiceState = .ready
        place(ready, target: nil, generation: generation)
    }

    static func requestedEngineKind(for profile: DJVoiceProfile) -> DJVoiceEngineKind {
        switch profile.engine {
        case .kokoroMLX, .kokoroCoreML: return .kokoroCoreML
        case .listenify: return .listenify
        case .appleSpeech: return .appleSpeech
        }
    }

    private func synthesizeAndProcess(
        text: String,
        targetSongId: String?,
        generation: Int,
        kind: SpeechKind
    ) async -> ReadySpeech? {
        let spokenText: String
        if kind == .preview {
            spokenText = text
        } else {
            spokenText = DJSegmentPlanner.sanitizedSpeech(CleanMusicEngine.shared.filterDJAnnouncement(text))
            guard !DJSegmentPlanner.plain(spokenText).isEmpty else { return nil }
        }
        let profile = effectiveProfile
        let requestedKind = Self.requestedEngineKind(for: profile)
        if requestedKind == .kokoroCoreML, !Self.voiceModelOptedIn, !DJVoiceSettings.automaticFallback { return nil }
        if voiceState == .preparing { voiceState = .generating }
        let request = DJVoiceRequest(
            text: spokenText,
            voiceId: profile.voiceId,
            language: profile.language,
            speechRate: profile.speechRate,
            processingFingerprint: profile.processing.fingerprint(),
            engineKind: requestedKind
        )
        speechRequestedAt = Date()
        let audio: DJVoiceAudio
        do {
            audio = try await DJVoiceManager.shared.synthesize(request)
        } catch {
            OpenTuneLog.intelligence.error("DJ voice synthesis unavailable; continuing without voice: \(error.localizedDescription, privacy: .public)")
            if kind != .preview {
                await AXRecoveryEngine.shared.recordFailure("speech", policy: AXRecoveryEngine.speechPolicy)
            }
            AXDiagnosticsEngine.shared.increment("narration.synthesisFailed")
            voiceState = .failed
            return nil
        }
        await AXRecoveryEngine.shared.recordSuccess("speech")
        guard generation == self.generation, !Task.isCancelled else { return nil }
        let processed: DJVoiceProcessedAudio
        do {
            processed = try await processor.process(
                fileURL: audio.fileURL, config: profile.processing, preset: profile.processingPreset
            )
        } catch is CancellationError {
            return nil
        } catch DJVoiceProcessingError.cancelled {
            return nil
        } catch {
            OpenTuneLog.intelligence.error("DJ voice processing failed; speaking the line unprocessed: \(error.localizedDescription, privacy: .public)")
            processed = DJVoiceProcessedAudio(
                fileURL: audio.fileURL, duration: audio.duration, peakDb: nil,
                appliedStages: [], skippedStages: ["processing (failed)"]
            )
        }
        voiceState = .ready
        return ReadySpeech(audio: audio, processed: processed, text: text, targetSongId: targetSongId, kind: kind)
    }

    private func place(_ ready: ReadySpeech, target: Song?, generation: Int) {
        placementTask?.cancel()
        let profile = effectiveProfile
        placementTask = Task { [weak self] in
            guard let self else { return }
            switch ready.kind {
            case .greeting, .summary:
                await self.placeSessionSpeech(ready, generation: generation)
            case .batchTransition, .segmentIntro:
                await self.placeBatchTransition(ready, generation: generation)
            case .commentary:
                guard let target else { return }
                await self.placeCommentary(ready, target: target, profile: profile, generation: generation)
            case .preview:
                await self.speak(ready, duckDuration: 0.3, generation: generation)
            }
        }
    }

    private func placeSessionSpeech(_ ready: ReadySpeech, generation: Int) async {
        let profile = effectiveProfile
        await speak(ready, duckDuration: TimeInterval(profile.duckFadeIn), generation: generation)
    }

    private func placeBatchTransition(_ ready: ReadySpeech, generation: Int) async {
        while voiceState == .speaking || voiceState == .paused {
            try? await Task.sleep(for: .milliseconds(200))
            guard generation == self.generation, !Task.isCancelled else { return }
        }
        await placeSessionSpeech(ready, generation: generation)
        if generation == self.generation, activeKind != .batchTransition {
            finishBatchAnnouncement()
        }
    }

    private func placeCommentary(
        _ ready: ReadySpeech,
        target: Song,
        profile: DJVoiceProfile,
        generation: Int
    ) async {
        guard let player else { return }
        let speechDuration = ready.processed.duration
        let outgoingId = player.current?.videoId
        while true {
            guard generation == self.generation, !Task.isCancelled else { return }
            guard player.current != nil, player.isPlaying else {
                await speak(ready, duckDuration: TimeInterval(profile.duckFadeIn), generation: generation)
                return
            }
            if player.current?.videoId == target.videoId {
                if profile.speakOverIntros {
                    await speak(ready, duckDuration: TimeInterval(profile.duckFadeIn), generation: generation)
                }
                return
            }
            guard player.current?.videoId == outgoingId else { return }
            let remaining = player.duration - player.precisePosition
            guard player.duration > 0, remaining > 0 else {
                await speak(ready, duckDuration: TimeInterval(profile.duckFadeIn), generation: generation)
                return
            }
            let available = remaining - crossfadeLead(for: player)
            if available < speechDuration {
                await speak(ready, duckDuration: TimeInterval(profile.duckFadeIn), generation: generation)
                return
            }
            let startIn = available - speechDuration
            if startIn <= 0.15 {
                await speak(ready, duckDuration: TimeInterval(profile.duckFadeIn), generation: generation)
                return
            }
            try? await Task.sleep(for: .seconds(min(startIn, 5)))
        }
    }

    private func crossfadeLead(for player: Player) -> TimeInterval {
        let crossfade = player.transitionProfile.crossfades ? player.transitionProfile.crossfadeDuration : 0
        return crossfade + 1.0
    }

    private func speak(_ ready: ReadySpeech, duckDuration: TimeInterval, generation: Int) async {
        guard generation == self.generation, !Task.isCancelled, !isMuted else { return }
        guard voiceState != .speaking, voiceState != .paused else { return }
        guard let player else { return }
        if ready.kind != .preview, player.current != nil, !player.isPlaying {
            voiceState = .idle
            return
        }
        let profile = effectiveProfile
        let speech: AVAudioPlayer
        do {
            speech = try AVAudioPlayer(contentsOf: ready.processed.fileURL)
        } catch {
            OpenTuneLog.intelligence.error("DJ voice file could not be played; continuing without voice: \(error.localizedDescription, privacy: .public)")
            voiceState = .failed
            return
        }
        speech.isMeteringEnabled = true
        speech.volume = min(1, max(0, Float(profile.voiceVolume)))
        speech.prepareToPlay()

        activeKind = ready.kind
        speechPaused = false
        interruptedSpeech = false
        speechPlayer = speech

        if ready.kind == .preview {
            if player.isPlaying {
                let engine = AXAudioDuckingEngine(profile: profile, fadeInOverride: duckDuration)
                await AXAudioCoordinator.shared.duckMusic(player: player, engine: engine)
            }
        } else if player.isPlaying {
            // Exclusive narration: the DJ takes over completely — fade the
            // song out, pause it and hold it until the line is finished.
            pausedMusicForSpeech = true
            let fade = max(0.15, min(0.5, duckDuration))
            player.setDJVoiceDuckFactor(0, animated: true, duration: fade)
            try? await Task.sleep(for: .seconds(fade))
            guard generation == self.generation, !Task.isCancelled, !isMuted else {
                pausedMusicForSpeech = false
                stopSpeechAndRestore()
                return
            }
            player.pauseForDJVoice()
            observeMusicTakeover()
        }
        guard generation == self.generation, !Task.isCancelled, !isMuted else {
            stopSpeechAndRestore()
            return
        }
        voiceState = .speaking
        isExclusiveNarration = ready.kind != .preview
        if ready.kind == .preview {
            currentPreviewText = ready.text
        } else {
            currentNarrationText = ready.text
            if let requested = speechRequestedAt {
                AXDiagnosticsEngine.shared.recordLatency(
                    "narration.preparation", seconds: Date().timeIntervalSince(requested))
                speechRequestedAt = nil
            }
            AXDiagnosticsEngine.shared.increment("narration.spoken")
        }
        speech.play()
        if ready.targetSongId != nil { spokenSongIds.insert(ready.targetSongId!) }
        lastSpokenAt = Date()
        lastSpokenScript = ready.text
        await monitorSpeech(player: speech)
        guard !speechPaused else { return }
        finishSpeech()
    }

    private func monitorSpeech(player speech: AVAudioPlayer) async {
        while speech.isPlaying {
            speech.updateMeters()
            let power = speech.averagePower(forChannel: 0)
            let raw = power.isFinite ? max(0, min(1, (power + 50) / 50)) : 0
            speakingLevel = speakingLevel * 0.6 + raw * 0.4
            try? await Task.sleep(for: .seconds(0.1))
        }
    }

    private func finishSpeech() {
        speakingLevel = 0
        if voiceState == .speaking { voiceState = .idle }
        if activeKind == .preview { currentPreviewText = nil }
        currentNarrationText = nil
        isExclusiveNarration = false
        if activeKind == .batchTransition { finishBatchAnnouncement() }
        activeKind = nil
        speechPlayer = nil
        resumeMusicAfterSpeech()
    }

    private func finishBatchAnnouncement() {
        batchAnnouncementPending = false
        if activeGenerationKind == .batchTransition { activeGenerationKind = nil }
    }

    private func stopSpeechAndRestore() {
        placementTask?.cancel()
        placementTask = nil
        monitorTask?.cancel()
        monitorTask = nil
        speechPlayer?.stop()
        speechPlayer = nil
        speechPaused = false
        interruptedSpeech = false
        speakingLevel = 0
        if voiceState == .speaking || voiceState == .paused || voiceState == .preparing || voiceState == .generating {
            voiceState = .idle
        }
        if activeKind == .preview { currentPreviewText = nil }
        currentNarrationText = nil
        isExclusiveNarration = false
        activeKind = nil
        resumeMusicAfterSpeech()
    }

    /// If the DJ paused a playing song for narration, bring it back — unless the
    /// session ended (DJSession restores the pre-DJ snapshot itself) or the user
    /// took over playback in the meantime.
    private func resumeMusicAfterSpeech() {
        musicResumeObserver?.cancel()
        musicResumeObserver = nil
        let shouldResume = pausedMusicForSpeech && isSessionActive
        pausedMusicForSpeech = false
        guard let player else { return }
        if shouldResume {
            player.resume()
            player.restoreDJVoiceDuck(duration: TimeInterval(effectiveProfile.restoreDuration))
        } else {
            AXAudioCoordinator.shared.restoreMusic(
                player: player, engine: AXAudioCoordinator.shared.duckingEngine(for: effectiveProfile))
        }
    }

    /// While narration has the song paused, a manual resume means the user took
    /// control — stop talking rather than talk over music.
    private func observeMusicTakeover() {
        musicResumeObserver?.cancel()
        guard let player else { return }
        musicResumeObserver = player.$isPlaying
            .dropFirst()
            .filter { $0 }
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.pausedMusicForSpeech else { return }
                    self.pausedMusicForSpeech = false
                    self.stopSpeechAndRestore()
                }
            }
    }

    private func contextFor(
        target: Song,
        pick: DJPick?,
        current: Song?,
        memory: MusicMemorySnapshot,
        mode: DJListeningMode
    ) -> DJVoiceScriptGenerator.Context {
        let hour = Calendar.current.component(.hour, from: Date())
        if hour >= 23 || hour < 5 { return .lateNight }
        if let pick, pick.isNew {
            let key = MusicMemorySnapshot.artistKey(for: target)
            if (memory.artistAffinity[key] ?? 0) <= 0 { return .artistDiscovery }
            return .songIntro
        }
        if (memory.tracks[target.videoId]?.plays ?? 0) >= 5 { return .favoriteSong }
        switch mode {
        case .energy: return .energeticTransition
        case .chill: return .relaxedTransition
        default: break
        }
        return .transition(from: current, to: target)
    }

    private func commentaryWarranted(target: Song) -> Bool {
        let frequency = effectiveProfile.commentaryFrequency
        guard frequency != .off else { return false }
        if sessionOverlay.skipNextCommentary {
            sessionOverlay.skipNextCommentary = false
            return false
        }
        guard !spokenSongIds.contains(target.videoId), !skippedSongIds.contains(target.videoId) else { return false }
        if let lastSkip = lastSkipAt {
            let backoff: TimeInterval = frequency == .adaptive ? 600 : 180
            if Date().timeIntervalSince(lastSkip) < backoff { return false }
        }
        if let lastSpoken = lastSpokenAt {
            if Date().timeIntervalSince(lastSpoken) < minimumGap(for: frequency) { return false }
        }
        return true
    }

    private func minimumGap(for frequency: DJCommentaryFrequency) -> TimeInterval {
        switch frequency {
        case .off: return .infinity
        case .minimal: return 300
        case .balanced: return 120
        case .frequent: return 45
        case .adaptive:
            let elapsedMinutes = sessionStartedAt.map { Date().timeIntervalSince($0) / 60 } ?? 0
            return min(600, 120 + elapsedMinutes * 15)
        }
    }

    private func handleProfileChanged() {
        stopSpeechAndRestore()
        _ = nextGeneration()
        lastPreview = nil
        currentPreviewText = nil
    }

    private func handleInterruption(
        type: AVAudioSession.InterruptionType?,
        options: AVAudioSession.InterruptionOptions
    ) {
        guard let type else { return }
        switch type {
        case .began:
            guard voiceState == .speaking, let player = speechPlayer else { return }
            interruptedSpeech = true
            speechPaused = true
            player.pause()
            voiceState = .paused
            speakingLevel = 0
        case .ended:
            guard interruptedSpeech else {
                resumeMusicAfterSpeech()
                return
            }
            interruptedSpeech = false
            if options.contains(.shouldResume), let player = speechPlayer {
                speechPaused = false
                player.play()
                voiceState = .speaking
                monitorTask = Task { [weak self] in
                    guard let self else { return }
                    await self.monitorSpeech(player: player)
                    if !self.speechPaused { self.finishSpeech() }
                }
            } else {
                stopSpeechAndRestore()
            }
        @unknown default:
            break
        }
    }

    private func handleRouteChange(reason: AVAudioSession.RouteChangeReason?) {
        guard let reason else { return }
        switch reason {
        case .oldDeviceUnavailable:
            stopSpeechAndRestore()
        case .newDeviceAvailable, .categoryChange, .override, .wakeFromSleep, .noSuitableRouteForCategory,
             .routeConfigurationChange, .unknown:
            break
        @unknown default:
            break
        }
    }

    private func nextGeneration() -> Int {
        if activeGenerationKind == .batchTransition { finishBatchAnnouncement() }
        generation += 1
        generationTask?.cancel()
        generationTask = nil
        placementTask?.cancel()
        placementTask = nil
        return generation
    }
}
