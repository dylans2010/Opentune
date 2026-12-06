import Foundation
import OpenTunesCloudKit
import OpenTuneCore

/// Feeds the app's single listening-event source into the durable account
/// pipeline. Events are persisted locally first and removed only after the
/// backend accepts or de-duplicates them.
@MainActor
final class CloudListeningSync {
    private weak var services: CloudAccountServices?
    private var ingestor: ListeningEventIngestor?
    private var uploader: ListeningEventUploader?
    private var task: Task<Void, Never>?

    init(services: CloudAccountServices) {
        self.services = services
    }

    func start() {
        guard task == nil,
              let services,
              let account = services.account,
              let deviceID = services.deviceID else { return }

        let ingestor = ListeningEventIngestor(accountID: account.openTunesUserID)
        let uploader = ListeningEventUploader(
            accountID: account.openTunesUserID,
            deviceID: deviceID,
            ingestor: ingestor,
            client: services.cloudClient
        )
        self.ingestor = ingestor
        self.uploader = uploader

        task = Task { [weak self] in
            // Flush anything captured before the account connected.
            try? await uploader.uploadPending()

            for await event in ListeningEventBus.shared.events() {
                guard let self, !Task.isCancelled else { return }
                await self.record(event)
                try? await uploader.uploadPending()
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        ingestor = nil
        uploader = nil
    }

    private func record(_ event: OpenTuneCore.ListeningEvent) async {
        guard let services, let deviceID = services.deviceID, let ingestor else { return }
        switch event {
        case .session(let session):
            let kind: OpenTunesCloudKit.ListeningEvent.Kind
            if session.countsAsPlay {
                kind = session.isCompleted ? .songCompleted : .songStarted
            } else if session.isSkip {
                kind = .songSkipped
            } else {
                kind = .songStarted
            }
            let cloud = OpenTunesCloudKit.ListeningEvent(
                id: session.id.uuidString,
                kind: kind,
                songID: session.song.videoId,
                artistID: session.song.artistId,
                albumID: session.song.albumId,
                positionSeconds: Double(session.listenedMs) / 1000,
                durationSeconds: Double(session.trackDurationMs) / 1000,
                occurredAt: session.endedAt,
                deviceID: deviceID,
                sessionID: services.sessionID,
                source: session.isOffline ? "offline" : "stream"
            )
            _ = try? await ingestor.record(cloud)
        case .likeChanged(let song, let liked, let date):
            let cloud = OpenTunesCloudKit.ListeningEvent(
                kind: liked ? .songFavorited : .songDisliked,
                songID: song.videoId,
                artistID: song.artistId,
                albumID: song.albumId,
                occurredAt: date,
                deviceID: deviceID,
                sessionID: services.sessionID,
                source: "library"
            )
            _ = try? await ingestor.record(cloud)
        case .historyCleared:
            return
        }
    }
}
