import Foundation
import OpenTunesCloudKit
import OpenTuneCore

/// Publishes this device's real playback state and executes commands sent to
/// it by another signed-in device. Nothing is reported unless the player
/// actually has that state.
@MainActor
final class CloudPlaybackSync {
    private weak var player: Player?
    private weak var services: CloudAccountServices?
    private var publisher: PlaybackPresencePublisher?
    private var remote: RemotePlaybackService?
    private var presenceTask: Task<Void, Never>?
    private var commandTask: Task<Void, Never>?

    init(player: Player, services: CloudAccountServices) {
        self.player = player
        self.services = services
    }

    func start() {
        guard publisher == nil,
              let services,
              let account = services.account,
              let deviceID = services.deviceID,
              let sessionID = services.sessionID else { return }

        let firebaseUID = account.firebaseUID
        let realtime = services.realtime
        let client = services.cloudClient
        let publisher = PlaybackPresencePublisher(
            firebaseUID: firebaseUID,
            deviceID: deviceID,
            realtime: realtime
        )
        let remote = RemotePlaybackService(
            firebaseUID: firebaseUID,
            deviceID: deviceID,
            client: client,
            realtime: realtime
        )
        self.publisher = publisher
        self.remote = remote

        presenceTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.services?.sessionID != nil else { return }
                await self.publish(force: false)
                try? await Task.sleep(for: .seconds(15))
            }
        }

        commandTask = Task { [weak self, remote] in
            var stream = await remote.incomingCommands()
            do {
                for try await command in stream {
                    guard let self else { return }
                    await self.execute(command, remote: remote)
                }
            } catch {
                // A dropped realtime stream is retried by the next launch or
                // foreground sync; it never fabricates execution.
            }
            _ = stream
        }
    }

    func stop() {
        presenceTask?.cancel()
        commandTask?.cancel()
        presenceTask = nil
        commandTask = nil
        publisher = nil
        remote = nil
    }

    private func publish(force: Bool) async {
        guard let player, let services,
              let account = services.account,
              let deviceID = services.deviceID,
              let sessionID = services.sessionID,
              let publisher else { return }

        let current = player.current
        let track = current.map {
            PlaybackTrack(
                id: $0.videoId,
                title: $0.title,
                artist: $0.artist,
                album: $0.albumName,
                artworkURL: $0.thumbnailUrl,
                durationSeconds: player.duration
            )
        }
        let snapshot = PlaybackSnapshot(
            deviceID: deviceID,
            deviceName: account.displayName ?? "OpenTune",
            platform: .iOS,
            sessionID: sessionID,
            track: track,
            isPlaying: player.isPlaying,
            positionSeconds: player.progress.position,
            durationSeconds: player.duration,
            shuffleEnabled: player.shuffled,
            repeatMode: Self.repeatMode(player.repeatMode),
            queueCount: player.queue.count
        )
        try? await publisher.publish(snapshot, force: force)
    }

    private func execute(_ command: RemoteCommand, remote: RemotePlaybackService) async {
        guard let player, let services,
              command.targetDeviceID == services.deviceID,
              command.expiresAt > Date() else { return }

        do {
            switch command.type {
            case .play, .resume:
                if !player.isPlaying { player.toggle() }
            case .pause:
                if player.isPlaying { player.toggle() }
            case .next:
                player.next()
            case .previous:
                player.previous()
            case .seek:
                guard let position = command.parameters.positionSeconds else {
                    throw CloudError.invalidPayload("Seek requires a position.")
                }
                player.seek(to: position)
            default:
                throw CloudError.invalidPayload("That command is not supported on this device.")
            }
            try await remote.acknowledge(command.id, state: .acknowledged)
            await publish(force: true)
        } catch {
            try? await remote.acknowledge(
                command.id,
                state: .failed,
                detail: (error as? CloudError)?.localizedDescription ?? "The command could not run."
            )
        }
    }

    private static func repeatMode(_ mode: RepeatMode) -> PlaybackRepeatMode {
        switch mode {
        case .one: return .one
        case .all: return .all
        default: return .off
        }
    }
}
