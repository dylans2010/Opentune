import AVFoundation
import Combine
import Foundation
import OpenTuneCore

/// The contract type for voice feedback kinds.
///
/// Slice B defines the cases as `DJVoiceFeedbackAction`; this alias makes
/// the contract spelling `DJVoiceFeedback.Kind` resolve to that same type,
/// so the coordinator API and the Core feedback helpers
/// (`DJVoiceFeedback.applying(_:to:)`, `DJVoiceFeedback.overlay(for:)`)
/// speak about one kind. Do not redefine the cases here.
extension DJVoiceFeedback {
    typealias Kind = DJVoiceFeedbackAction
}

/// Coordinates the DJ voice: proactive commentary generation, ducked speech
/// playback, previews, feedback, and the fallback hierarchy.
///
/// The voice model is optional and on-demand: the coordinator never triggers
/// a model download, never requires the model to be present, and never lets
/// a voice failure touch the music. When synthesis is unavailable the DJ
/// simply stays silent — music plays on uninterrupted, and the music volume
/// is always restored. User-facing copy here is generic ("DJ voice", "voice
/// model"); no model name ever appears in a string the user can see.
///
/// Speech is played with a dedicated `AVAudioPlayer`, never through the
/// engine graph, so voice playback cannot mutate the music graph. Music is
/// ducked only through `Player`'s duck factor, which scales both the AVPlayer
/// and engine paths without pausing music or touching base volume, sleep
/// fade, or crossfade state.
@MainActor
final class DJVoicePlaybackCoordinator: ObservableObject {
    static let shared = DJVoicePlaybackCoordinator()

    /// Whether the listener opted into the voice model ("Use Voice Model
    /// for DJ", `djvoice.useVoiceModel`, default OFF). Slice C owns the
    /// toggle UI; slice A owns the download. The coordinator only reads it,
    /// and never triggers a download.
    static var voiceModelOptedIn: Bool {
        UserDefaults.standard.bool(forKey: "djvoice.useVoiceModel")
    }

    /// Whether the DJ voice is enabled at all (master "DJ Voice" switch,
    /// `djvoice.enabled`, default ON). Mirrors `voiceModelOptedIn`: the
    /// coordinator only reads it. Entry points below return early when it
    /// is off, so the toggle genuinely silences the DJ instead of only
    /// changing footer copy.
    static var isVoiceEnabled: Bool { DJVoiceSettings.voiceEnabled }

    @Published private(set) var voiceState: DJVoiceState = .idle
    @Published private(set) var speakingLevel: Float = 0
    @Published private(set) var isMuted = false
    @Published private(set) var currentPreviewText: String?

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

    private var isSessionActive = false
    private var lastMode: DJListeningMode = .forYou
    private var sessionStartedAt: Date?
    private var lastSpokenAt: Date?
    private var lastSkipAt: Date?
    private var lastSpokenScript: String?
    private var spokenSongIds: Set<String> = []
    private var skippedSongIds: Set<String> = []
    private var lastQueueSignature = ""
    private var synthesisBackoffUntil: Date?
    private var lastPreview: ReadySpeech?
    private var batchAnnouncementPending = false
    /// Session-only feedback adjustments, from `DJVoiceFeedback.overlay(for:)`.
    /// Never persisted; reset on session start. The effective profile is the
    /// stored profile with this overlay applied.
    private var sessionOverlay = DJVoiceSessionOverlay()

    /// The profile generation, synthesis, gating and ducking actually use:
    /// the stored active profile with the session-only feedback overlay
    /// applied. The stored profile is never modified by the overlay.
    private var effectiveProfile: DJVoiceProfile {
        sessionOverlay.applying(to: DJVoiceProfileManager.shared.activeProfile)
    }
    /// Kind of the generation currently in flight, if any. Commentary
    /// generation must not cancel an in-flight greeting/summary: the session
    /// start hook and the first queue update arrive back-to-back, and without
    /// this the greeting would be cancelled before it ever synthesized.
    private var activeGenerationKind: SpeechKind?
    private var profileObserver: AnyCancellable?
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?

    private enum SpeechKind: Equatable {
        case greeting
        case summary
        case commentary
        case batchTransition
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

    // MARK: - Attachment and session lifecycle

    func attach(player: Player) {
        self.player = player
    }

    func sessionStarted(mode: DJListeningMode) {
        lastMode = mode
        isSessionActive = true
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

    // MARK: - Previews

    func preview(text: String) async {
        guard Self.isVoiceEnabled else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isMuted else { return }
        if voiceState == .speaking || voiceState == .paused {
            stopSpeechAndRestore()
            _ = nextGeneration()
        }
        guard canBeginSpeech else { return }
        // An explicit preview is the listener asking to hear the voice, so it
        // clears the backoff a previous failure left behind instead of
        // staying silent for the next minute.
        synthesisBackoffUntil = nil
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

    /// True when no speech is in flight or playing, so a new line can start.
    /// Every entry point checks this instead of comparing the state itself:
    /// the old comparisons listed `.idle`/`.ready`/`.failed` but the
    /// synthesis step leaves the state at `.generating`, which made every
    /// preview return before a single sample was played.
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

    // MARK: - Feedback
    //
    // Two paths, both from Core's `DJVoiceFeedback`:
    // - Permanent: `applying(_:to:)` returns a profile copy with the
    //   feedback baked in; it is saved via `updateActiveProfile`, so the
    //   change lasts across sessions.
    // - Session-only: `overlay(for:)` returns a `DJVoiceSessionOverlay`
    //   merged into `sessionOverlay`; it shapes `effectiveProfile` for
    //   this session and is never persisted.
    // Two cases stay session-only by design: `.skipCommentary` skips one
    // commentary (its permanent equivalent would silence the DJ forever),
    // and `.muteDJ` mutes the voice for this session (a permanent mute is
    // a settings action, not a feedback tap).

    func applyVoiceFeedback(_ feedback: DJVoiceFeedback.Kind) {
        switch feedback {
        case .skipCommentary:
            mergeSessionOverlay(DJVoiceFeedback.overlay(for: feedback))
            skipCommentary()
        case .muteDJ:
            mergeSessionOverlay(DJVoiceFeedback.overlay(for: feedback))
            setMuted(true)
        case .talkLess, .talkMore, .shorterIntros, .moreDetail, .moreInsights, .lessRepetition:
            // Persisted only: the saved profile changes immediately, so
            // merging the session overlay too would apply the step twice.
            let updated = DJVoiceFeedback.applying(feedback, to: DJVoiceProfileManager.shared.activeProfile)
            guard updated != DJVoiceProfileManager.shared.activeProfile else { return }
            DJVoiceProfileManager.shared.updateActiveProfile { $0 = updated }
        }
    }

    /// Merges a session-only overlay into the running one. Steps compose
    /// (two "talk less" taps step twice across calls only via the persisted
    /// profile; the overlay itself clamps each step to -1...1), category
    /// sets union, and mute/skip flags stick until the session ends.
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

    // MARK: - Generation pipeline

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
        if !mandatoryHandoff, let backoff = synthesisBackoffUntil, Date() < backoff { return }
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

    /// Synthesizes text and processes the result. Returns nil (silently) when
    /// the voice is unavailable: synthesis failure is a first-class silent-DJ
    /// path, never an error state and never a reason to touch the music. The
    /// manager owns engine fallback (voice model, then system speech); this
    /// coordinator never triggers a model download.
    private func synthesizeAndProcess(
        text: String,
        targetSongId: String?,
        generation: Int,
        kind: SpeechKind
    ) async -> ReadySpeech? {
        let profile = effectiveProfile
        // The voice model is opt-in ("Use Voice Model for DJ",
        // `djvoice.useVoiceModel`, default OFF) and on-demand: this
        // coordinator never triggers a download. When the listener has not
        // opted in and the profile engine is a voice-model engine, synthesis
        // still runs — the manager falls back to the system voice when
        // automatic fallback is on, so the DJ speaks with the system voice
        // until the download finishes (as the Customize Voice footer says).
        // Only when automatic fallback is off too does the DJ stay silent
        // and music play on.
        if !Self.voiceModelOptedIn, profile.engine != .appleSpeech, !DJVoiceSettings.automaticFallback { return nil }
        if voiceState == .preparing { voiceState = .generating }
        let request = DJVoiceRequest(
            text: text,
            voiceId: profile.voiceId,
            language: profile.language,
            speechRate: profile.speechRate,
            processingFingerprint: profile.processing.fingerprint()
        )
        let audio: DJVoiceAudio
        do {
            audio = try await DJVoiceManager.shared.synthesize(request)
        } catch {
            OpenTuneLog.intelligence.error("DJ voice synthesis unavailable; continuing without voice: \(error.localizedDescription, privacy: .public)")
            // Only proactive commentary backs off. A preview the listener
            // asked for reports the failure and can be tried again at once.
            if kind != .preview { synthesisBackoffUntil = Date().addingTimeInterval(60) }
            voiceState = .failed
            return nil
        }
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
            // The effects chain is cosmetic: losing it must not lose the line,
            // so the DJ speaks the unprocessed render and nothing is reported
            // as applied.
            OpenTuneLog.intelligence.error("DJ voice processing failed; speaking the line unprocessed: \(error.localizedDescription, privacy: .public)")
            processed = DJVoiceProcessedAudio(
                fileURL: audio.fileURL, duration: audio.duration, peakDb: nil,
                appliedStages: [], skippedStages: ["processing (failed)"]
            )
        }
        // Synthesis succeeded: the line is ready to be placed. Callers that
        // speak straight away (previews) rely on this, and `speak` refuses to
        // start from a state that still says "generating".
        voiceState = .ready
        return ReadySpeech(audio: audio, processed: processed, text: text, targetSongId: targetSongId, kind: kind)
    }

    // MARK: - Placement (never delay or overlap music)

    private func place(_ ready: ReadySpeech, target: Song?, generation: Int) {
        placementTask?.cancel()
        let profile = effectiveProfile
        placementTask = Task { [weak self] in
            guard let self else { return }
            switch ready.kind {
            case .greeting, .summary:
                await self.placeSessionSpeech(ready, generation: generation)
            case .batchTransition:
                await self.placeBatchTransition(ready, generation: generation)
            case .commentary:
                guard let target else { return }
                await self.placeCommentary(ready, target: target, profile: profile, generation: generation)
            case .preview:
                await self.speak(ready, duckDuration: 0.3, generation: generation)
            }
        }
    }

    /// Session greeting/summary: spoken as soon as it is ready. A greeting is
    /// only worth hearing at the moment the session starts, so it is not held
    /// back to the tail of the current song — it ducks the music and speaks
    /// over it, the way a radio host talks into the first record.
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

    /// Commentary placement. Preferred: fit entirely in the gap before the
    /// next track's crossfade starts, so speech never overlaps a transition.
    /// When the line no longer fits before the boundary it is spoken now,
    /// ducked over the current song, instead of being thrown away — a line
    /// that never plays is the same as no DJ voice at all. The only lines
    /// still dropped are ones whose song changed under them, and ones that
    /// would talk over an intro the profile forbids.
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
                // Nothing is playing: there is no boundary to wait for.
                await speak(ready, duckDuration: TimeInterval(profile.duckFadeIn), generation: generation)
                return
            }
            if player.current?.videoId == target.videoId {
                // Already on the target: only speak over its intro when the
                // profile allows it.
                if profile.speakOverIntros {
                    await speak(ready, duckDuration: TimeInterval(profile.duckFadeIn), generation: generation)
                }
                return
            }
            // The song changed to something else: this commentary belongs to
            // the old boundary. Drop it rather than chasing the new song.
            guard player.current?.videoId == outgoingId else { return }
            let remaining = player.duration - player.precisePosition
            guard player.duration > 0, remaining > 0 else {
                await speak(ready, duckDuration: TimeInterval(profile.duckFadeIn), generation: generation)
                return
            }
            let available = remaining - crossfadeLead(for: player)
            if available < speechDuration {
                // It does not fit before the transition any more: speak now
                // over the current song rather than losing the line.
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

    /// Seconds before the current track's end that belong to the transition:
    /// the configured crossfade duration plus a safety margin. Speech must
    /// finish before this window opens.
    private func crossfadeLead(for player: Player) -> TimeInterval {
        let crossfade = player.transitionProfile.crossfades ? player.transitionProfile.crossfadeDuration : 0
        return crossfade + 1.0
    }

    // MARK: - Speech playback

    private func speak(_ ready: ReadySpeech, duckDuration: TimeInterval, generation: Int) async {
        guard generation == self.generation, !Task.isCancelled, !isMuted else { return }
        // Never talk over speech that is already running.
        guard voiceState != .speaking, voiceState != .paused else { return }
        guard let player else { return }
        if ready.kind != .preview, player.current != nil, !player.isPlaying {
            // Music is paused on purpose; do not talk over the pause.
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

        // Duck first, then talk: music drops over the profile fade before the
        // first word, and is restored over the profile restore duration after
        // the last one. When nothing is playing there is nothing to duck.
        if player.isPlaying {
            let duckTarget = Float(1.0 - Double(profile.ducking))
            if duckTarget < 1 {
                player.setDJVoiceDuckFactor(duckTarget, animated: true, duration: duckDuration)
                if duckDuration > 0 {
                    try? await Task.sleep(for: .seconds(duckDuration))
                }
            }
        }
        guard generation == self.generation, !Task.isCancelled, !isMuted else {
            stopSpeechAndRestore()
            return
        }
        voiceState = .speaking
        if ready.kind == .preview { currentPreviewText = ready.text }
        speech.play()
        if ready.targetSongId != nil { spokenSongIds.insert(ready.targetSongId!) }
        lastSpokenAt = Date()
        lastSpokenScript = ready.text
        await monitorSpeech(player: speech)
        // A pause (interruption or preview pause) exits the monitor without
        // finishing: the player, the duck, and the resume path stay intact.
        guard !speechPaused else { return }
        finishSpeech()
    }

    /// Polls real metering until the speech player stops. Real levels only:
    /// average power from the player, mapped to 0...1, never simulated.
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
        if activeKind == .batchTransition { finishBatchAnnouncement() }
        activeKind = nil
        speechPlayer = nil
        restoreMusicVolume()
    }

    private func finishBatchAnnouncement() {
        batchAnnouncementPending = false
        if activeGenerationKind == .batchTransition { activeGenerationKind = nil }
    }

    /// Stops any speech in progress and restores full music volume. Every
    /// exit path (skip, session end, interruption, route change, mute, profile
    /// change) goes through here so music is never left ducked.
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
        activeKind = nil
        restoreMusicVolume()
    }

    private func restoreMusicVolume() {
        player?.restoreDJVoiceDuck(duration: effectiveProfile.restoreDuration)
    }

    // MARK: - Gating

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

    /// Timing/repetition gate for commentary. The script generator itself
    /// enforces the rest — frequency `.off`, the context's category being
    /// disabled, the `.minimal` context allow-list, and session
    /// greeting/summary flags — by returning `nil`, so this gate does not
    /// duplicate those rules. What it owns: one intro per song per session,
    /// never right after a skip, minimum gaps between spoken lines, and the
    /// session-only "skip next commentary" flag.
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

    // MARK: - Interruption and route changes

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
                // Not our speech: make sure music is not left ducked.
                restoreMusicVolume()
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
            // Headphones/speaker pulled: stop talking and restore the music.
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
