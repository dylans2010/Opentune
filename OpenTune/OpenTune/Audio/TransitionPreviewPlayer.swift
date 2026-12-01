import AVFoundation
import OpenTuneCore

@MainActor
final class TransitionPreviewPlayer: ObservableObject {
    @Published private(set) var isPlaying = false
    @Published private(set) var isPreparing = false
    @Published var message: String?

    private struct Rendered: @unchecked Sendable {
        var buffer: AVAudioPCMBuffer?
    }

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var attached = false
    private var token = 0
    private var resume: (@MainActor () -> Void)?

    /// Previews the transition the automatic system would actually execute for a
    /// pair: the resolved profile (override / preset / generated / global) planned
    /// with the real cached analysis, or the plain fallback when no analysis is
    /// cached. Never fabricates analysis. When no plan exists the preview says
    /// the pair will play normally instead of pretending a transition happened,
    /// and when the files cannot be premixed it says live playback will use the
    /// two-player fade, which this throwaway-engine preview cannot render.
    func playAutomatic(outgoing: Song, incoming: Song, profile: TransitionProfile, player: Player) {
        guard let outgoingURL = player.localURL(for: outgoing), let incomingURL = player.localURL(for: incoming) else {
            message = String(localized: "Preview needs the current and the next song downloaded: it plays the real mix of the two files.")
            return
        }
        stop()
        token += 1
        let current = token
        message = nil
        isPreparing = true
        pauseMainPlayerIfNeeded(player)
        Task {
            let outgoingAnalysis = await AudioAnalysisStore.shared.cached(outgoing.videoId)
            let incomingAnalysis = await AudioAnalysisStore.shared.cached(incoming.videoId)
            let plan = TransitionPlanner.planAutomatic(
                profile: profile,
                outgoing: .init(duration: outgoingAnalysis?.durationSeconds ?? Double(outgoing.durationMs) / 1000, analysis: outgoingAnalysis),
                incoming: .init(duration: incomingAnalysis?.durationSeconds ?? Double(incoming.durationMs) / 1000, analysis: incomingAnalysis)
            )
            guard current == token else { return }
            isPreparing = false
            guard let plan else {
                message = String(localized: "Automatic transitions would play these songs normally — they are too short to overlap.")
                finish(current)
                return
            }
            guard TransitionMixBuilder.canPremix(outgoing: outgoingURL, incoming: incomingURL) else {
                message = String(localized: "These files can't be premixed (different sample rates or layouts). Live playback will fade them between two players instead, which this preview can't play.")
                finish(current)
                return
            }
            renderAndStart(outgoing: outgoingURL, incoming: incomingURL, plan: plan, token: current)
        }
    }

    func play(outgoing: URL, incoming: URL, plan: TransitionPlan, player: Player) {
        stop()
        token += 1
        let current = token
        message = nil
        isPreparing = true
        pauseMainPlayerIfNeeded(player)
        renderAndStart(outgoing: outgoing, incoming: incoming, plan: plan, token: current)
    }

    private func pauseMainPlayerIfNeeded(_ player: Player) {
        guard player.isPlaying else { return }
        player.pause()
        resume = { [weak player] in
            guard let player, !player.isPlaying else { return }
            player.toggle()
        }
    }

    private func renderAndStart(outgoing: URL, incoming: URL, plan: TransitionPlan, token current: Int) {
        Task {
            let rendered = await Task.detached(priority: .userInitiated) {
                Rendered(buffer: TransitionMixBuilder.preview(outgoing: outgoing, incoming: incoming, plan: plan, lead: 4, tail: 4))
            }.value
            guard current == token else { return }
            isPreparing = false
            guard let buffer = rendered.buffer else {
                message = String(localized: "These two files can't be mixed: they use different sample rates or channel layouts, or one is too short.")
                finish(current)
                return
            }
            start(buffer, token: current)
        }
    }

    private func start(_ buffer: AVAudioPCMBuffer, token current: Int) {
        if !attached {
            engine.attach(node)
            attached = true
        }
        engine.disconnectNodeOutput(node)
        engine.connect(node, to: engine.mainMixerNode, format: buffer.format)
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            try engine.start()
        } catch {
            message = String(localized: "The preview couldn't start: \(error.localizedDescription)")
            finish(current)
            return
        }
        node.scheduleBuffer(buffer, at: nil, options: [], completionCallbackType: .dataPlayedBack) { @Sendable [weak self] _ in
            Task { @MainActor [weak self] in self?.finish(current) }
        }
        node.play()
        isPlaying = true
    }

    func stop() {
        guard isPlaying || isPreparing || resume != nil else { return }
        finish(token)
    }

    private func finish(_ finished: Int) {
        guard finished == token else { return }
        token += 1
        if attached { node.stop() }
        if engine.isRunning { engine.stop() }
        isPlaying = false
        isPreparing = false
        let resume = self.resume
        self.resume = nil
        resume?()
    }
}
