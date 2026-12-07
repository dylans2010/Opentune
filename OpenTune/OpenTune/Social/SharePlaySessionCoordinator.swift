import Foundation
import OpenSocialKit

/// Keeps a live SharePlay session in step with this device's playback.
///
/// While a real `GroupSession` is joined, a track change or play/pause the user
/// makes here is broadcast to the group; commands arriving from the group are
/// applied through `OpenTuneSocialPlaybackBridge`, which marks its own
/// programmatic changes as suppressed, so they are never echoed back.
@MainActor
final class SharePlaySessionCoordinator {
    private weak var socialCenter: SocialCenter?
    private var task: Task<Void, Never>?
    private var lastTrackId: String?
    private var lastIsPlaying: Bool?

    init(socialCenter: SocialCenter) {
        self.socialCenter = socialCenter
    }

    func start() {
        guard task == nil, let bridge = socialCenter?.ecosystem.bridges.playback else { return }
        task = Task { [weak self] in
            for await event in bridge.playbackEvents() {
                guard let self, !Task.isCancelled else { break }
                await self.handle(event)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        lastTrackId = nil
        lastIsPlaying = nil
    }

    private func handle(_ event: SocialPlaybackEvent) async {
        guard let service = socialCenter?.ecosystem.sharePlayService else { return }
        guard service.isSharePlayActive else {
            lastTrackId = nil
            lastIsPlaying = nil
            return
        }
        let trackId = event.currentTrack?.id
        guard trackId != lastTrackId || event.isPlaying != lastIsPlaying else { return }
        lastTrackId = trackId
        lastIsPlaying = event.isPlaying
        do {
            try await service.broadcastLocalState(
                track: event.currentTrack,
                isPlaying: event.isPlaying,
                positionSeconds: event.positionSeconds,
                playbackRate: event.playbackRate
            )
        } catch {
            // A failed broadcast must never interrupt local playback; the service
            // records the error for its own UI.
        }
    }
}
