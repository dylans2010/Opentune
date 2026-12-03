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

    private var outgoingPreviewPlayer: AVPlayer?
    private var incomingPreviewPlayer: AVPlayer?
    private var outgoingLoader: StreamResourceLoader?
    private var incomingLoader: StreamResourceLoader?
    private var previewTask: Task<Void, Never>?

    /// Previews the transition the automatic system would actually execute for a
    /// pair: the resolved profile (override / preset / generated / global) planned
    /// with the real cached analysis, or the plain fallback when no analysis is
    /// cached. Never fabricates analysis. Uses sample-accurate premix when both
    /// tracks are local with matching format, and falls back to a two-player
    /// AVPlayer preview for streamed or mismatched-format pairs.
    func playAutomatic(outgoing: Song, incoming: Song, profile: TransitionProfile, player: Player) {
        stop()
        token += 1
        let current = token
        message = nil
        isPreparing = true
        pauseMainPlayerIfNeeded(player)
        let outgoingURL = player.localURL(for: outgoing)
        let incomingURL = player.localURL(for: incoming)
        Task {
            let outgoingAnalysis = await AudioAnalysisStore.shared.cached(outgoing.videoId)
            let incomingAnalysis = await AudioAnalysisStore.shared.cached(incoming.videoId)
            let plan = TransitionPlanner.planAutomatic(
                profile: profile,
                outgoing: .init(duration: outgoingAnalysis?.durationSeconds ?? Double(outgoing.durationMs) / 1000, analysis: outgoingAnalysis),
                incoming: .init(duration: incomingAnalysis?.durationSeconds ?? Double(incoming.durationMs) / 1000, analysis: incomingAnalysis)
            )
            guard current == token else { return }
            guard let plan else {
                isPreparing = false
                message = String(localized: "Automatic transitions would play these songs normally — they are too short to overlap.")
                finish(current)
                return
            }
            if let outgoingURL, let incomingURL, TransitionMixBuilder.canPremix(outgoing: outgoingURL, incoming: incomingURL) {
                renderAndStart(outgoing: outgoingURL, incoming: incomingURL, plan: plan, token: current)
            } else {
                await startTwoPlayerPreview(outgoing: outgoing, outgoingURL: outgoingURL, incoming: incoming, incomingURL: incomingURL, plan: plan, token: current)
            }
        }
    }

    func play(outgoing: URL, incoming: URL, plan: TransitionPlan, player: Player) {
        stop()
        token += 1
        let current = token
        message = nil
        isPreparing = true
        pauseMainPlayerIfNeeded(player)
        if TransitionMixBuilder.canPremix(outgoing: outgoing, incoming: incoming) {
            renderAndStart(outgoing: outgoing, incoming: incoming, plan: plan, token: current)
        } else {
            Task {
                await startTwoPlayerPreview(outgoingURL: outgoing, incomingURL: incoming, plan: plan, token: current)
            }
        }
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

    private func startTwoPlayerPreview(
        outgoing: Song? = nil,
        outgoingURL: URL? = nil,
        incoming: Song? = nil,
        incomingURL: URL? = nil,
        plan: TransitionPlan,
        token current: Int
    ) async {
        let outPrepared: (item: AVPlayerItem, loader: StreamResourceLoader?, isLocal: Bool)
        let inPrepared: (item: AVPlayerItem, loader: StreamResourceLoader?, isLocal: Bool)
        do {
            outPrepared = try await preparePreviewItem(song: outgoing, localURL: outgoingURL)
            guard current == token else { return }
            inPrepared = try await preparePreviewItem(song: incoming, localURL: incomingURL)
        } catch {
            guard current == token else { return }
            isPreparing = false
            message = String(localized: "The preview couldn't load one of the streams: \(error.localizedDescription)")
            finish(current)
            return
        }
        guard current == token else { return }

        let outPlayer = AVPlayer(playerItem: outPrepared.item)
        outPlayer.automaticallyWaitsToMinimizeStalling = true
        outPlayer.allowsExternalPlayback = false
        outPlayer.volume = 1

        let inPlayer = AVPlayer(playerItem: inPrepared.item)
        inPlayer.automaticallyWaitsToMinimizeStalling = true
        inPlayer.allowsExternalPlayback = false
        inPlayer.volume = 0

        outgoingPreviewPlayer = outPlayer
        incomingPreviewPlayer = inPlayer
        outgoingLoader = outPrepared.loader
        incomingLoader = inPrepared.loader

        let lead = 4.0
        let tail = 4.0
        let previewStart = max(0, plan.outgoingFadeStart - lead)
        if previewStart > 0 {
            _ = await outPlayer.seek(to: CMTime(seconds: previewStart, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        if plan.incomingStart > 0 {
            _ = await inPlayer.seek(to: CMTime(seconds: plan.incomingStart, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        guard current == token else { return }

        let outReady = await waitUntilReady(outPrepared.item, isLocal: outPrepared.isLocal, token: current)
        guard current == token else { return }
        let inReady = outReady ? await waitUntilReady(inPrepared.item, isLocal: inPrepared.isLocal, token: current) : false
        guard current == token else { return }
        guard outReady, inReady else {
            if outPrepared.item.status == .failed, !outPrepared.isLocal, let videoId = outgoing?.videoId {
                await Innertube.shared.reportStreamBlocked(videoId)
            }
            if inPrepared.item.status == .failed, !inPrepared.isLocal, let videoId = incoming?.videoId {
                await Innertube.shared.reportStreamBlocked(videoId)
            }
            isPreparing = false
            message = String(localized: "The preview couldn't buffer one of the tracks in time.")
            finish(current)
            return
        }

        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            isPreparing = false
            message = String(localized: "The preview couldn't start: \(error.localizedDescription)")
            finish(current)
            return
        }

        isPreparing = false
        isPlaying = true
        outPlayer.play()

        let incomingScale = Float(min(max(plan.incomingGainCompensation, 0.25), 1.0))
        previewTask = Task { @MainActor [weak self] in
            var incomingStarted = false
            while let self, current == self.token {
                try? await Task.sleep(for: .milliseconds(40))
                guard current == self.token else { return }
                if outPrepared.item.status == .failed || inPrepared.item.status == .failed {
                    self.message = String(localized: "The preview stopped because a stream failed.")
                    self.finish(current)
                    return
                }
                if incomingStarted {
                    let inElapsed = inPlayer.currentTime().seconds
                    if inElapsed.isFinite {
                        let time = inElapsed - plan.incomingStart + plan.incomingEntryDelay
                        let outTime = outPlayer.currentTime().seconds - plan.outgoingFadeStart
                        if outTime.isFinite, outTime < plan.fadeDuration, outPlayer.rate > 0 {
                            outPlayer.volume = Float(plan.outgoingGain(at: max(0, outTime)))
                        } else {
                            outPlayer.volume = 0
                            if outPlayer.rate > 0 { outPlayer.pause() }
                        }
                        inPlayer.volume = Float(plan.incomingGain(at: time)) * incomingScale
                        if time >= plan.totalDuration + tail {
                            self.finish(current)
                            return
                        }
                    }
                    continue
                }

                let pos = outPlayer.currentTime().seconds
                guard pos.isFinite else { continue }
                let time = pos - plan.outgoingFadeStart
                guard time >= 0 else { continue }
                outPlayer.volume = Float(plan.outgoingGain(at: time))
                if time >= plan.incomingEntryDelay {
                    incomingStarted = true
                    inPlayer.play()
                    inPlayer.volume = Float(plan.incomingGain(at: time)) * incomingScale
                }
            }
        }
    }

    private func preparePreviewItem(song: Song?, localURL: URL?) async throws -> (item: AVPlayerItem, loader: StreamResourceLoader?, isLocal: Bool) {
        if let localURL {
            return (AVPlayerItem(url: localURL), nil, true)
        }
        guard let song else { throw URLError(.fileDoesNotExist) }
        let stream = try await Innertube.shared.stream(song.videoId)
        let asset: AVURLAsset
        let loader: StreamResourceLoader?
        if stream.isHLS {
            loader = nil
            asset = AVURLAsset(url: stream.url, options: ["AVURLAssetHTTPHeaderFieldsKey": stream.headers])
        } else {
            let resource = StreamResourceLoader(
                videoId: song.videoId,
                url: stream.url,
                headers: stream.headers,
                contentLength: stream.contentLength
            )
            loader = resource
            asset = AVURLAsset(url: StreamResourceLoader.proxyURL(for: stream.url))
            asset.resourceLoader.setDelegate(resource, queue: .global(qos: .userInitiated))
        }
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 10
        return (item, loader, false)
    }

    private func waitUntilReady(_ item: AVPlayerItem, isLocal: Bool, token current: Int) async -> Bool {
        for _ in 0..<120 {
            guard current == token else { return false }
            if item.status == .failed { return false }
            if item.status == .readyToPlay, isLocal || item.isPlaybackLikelyToKeepUp {
                return true
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return item.status == .readyToPlay
    }

    func stop() {
        guard isPlaying || isPreparing || resume != nil else { return }
        finish(token)
    }

    private func finish(_ finished: Int) {
        guard finished == token else { return }
        token += 1
        previewTask?.cancel()
        previewTask = nil
        outgoingPreviewPlayer?.pause()
        outgoingPreviewPlayer?.replaceCurrentItem(with: nil)
        outgoingPreviewPlayer = nil
        incomingPreviewPlayer?.pause()
        incomingPreviewPlayer?.replaceCurrentItem(with: nil)
        incomingPreviewPlayer = nil
        outgoingLoader = nil
        incomingLoader = nil
        if attached { node.stop() }
        if engine.isRunning { engine.stop() }
        isPlaying = false
        isPreparing = false
        let resume = self.resume
        self.resume = nil
        resume?()
    }
}
