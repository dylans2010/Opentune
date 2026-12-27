import AppIntents
import Combine
import Foundation
import OpenTuneCore

/// Tells the system about actions people take inside the app, so supported system experiences can
/// learn their habits, and publishes what is playing as a relevant entity. Donations are hints: the
/// system decides whether to suggest anything. Actions that an App Intent performed are not donated
/// again, because the system already recorded them.
@MainActor
final class SiriDonationManager {
    static let shared = SiriDonationManager()

    private weak var manager: SiriManager?
    private var cancellables: Set<AnyCancellable> = []
    private var suppressedUntil = Date.distantPast
    private var lastDonation: [String: Date] = [:]
    private var relevanceTask: Task<Void, Never>?
    private static let minimumInterval: TimeInterval = 600

    private init() {}

    func attach(_ manager: SiriManager) {
        self.manager = manager
        cancellables.removeAll()
        guard FeatureFlags.isEnabled(FeatureFlags.appIntents) else { return }

        manager.player.$playbackSource
            .removeDuplicates()
            .dropFirst()
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self] source in self?.playbackSourceChanged(source) }
            .store(in: &cancellables)

        DJSession.shared.$isActive
            .removeDuplicates()
            .dropFirst()
            .filter { $0 }
            .sink { [weak self] _ in self?.djStarted() }
            .store(in: &cancellables)

        manager.player.$queue
            .map { _ in () }
            .merge(with: manager.player.$index.map { _ in () })
            .debounce(for: .seconds(3), scheduler: RunLoop.main)
            .sink { [weak self] in self?.updateRelevantEntities() }
            .store(in: &cancellables)
    }

    /// An App Intent is running: whatever it starts is not an in-app action.
    func noteIntentExecution() {
        suppressedUntil = Date().addingTimeInterval(4)
    }

    private func shouldDonate(_ key: String) -> Bool {
        let now = Date()
        guard now > suppressedUntil else { return false }
        if let last = lastDonation[key], now.timeIntervalSince(last) < Self.minimumInterval { return false }
        lastDonation[key] = now
        return true
    }

    private func playbackSourceChanged(_ source: PlaybackSource?) {
        guard let manager, let source else { return }
        switch source {
        case let .route(_, _, .playlist(id)):
            guard let playlist = manager.library.playlist(id), shouldDonate("playlist:\(id)") else { return }
            let intent = PlayPlaylistIntent()
            intent.playlist = PlaylistEntity(playlist)
            _ = IntentDonationManager.shared.donate(intent: intent)
        case .library(_, _, .likedSongs):
            guard shouldDonate("favorites") else { return }
            _ = IntentDonationManager.shared.donate(intent: PlayFavoritesIntent())
        default:
            break
        }
    }

    private func djStarted() {
        guard #available(iOS 27.3, *), shouldDonate("dj") else { return }
        _ = IntentDonationManager.shared.donate(intent: StartListenifyDJIntent())
    }

    /// Publishes the current song, and the playlist it is playing from, for the system's Now Playing context.
    private func updateRelevantEntities() {
        guard #available(iOS 27.3, *), let manager else { return }
        let song = manager.player.current
        var playlist: LocalPlaylist?
        if case let .route(_, _, .playlist(id))? = manager.player.playbackSource { playlist = manager.library.playlist(id) }
        var entities: [any AppEntity] = []
        if let song { entities.append(manager.entity(song)) }
        if let playlist { entities.append(manager.entity(playlist)) }
        relevanceTask?.cancel()
        relevanceTask = Task {
            if entities.isEmpty {
                try? await RelevantEntities.shared.removeAllEntities(for: .audio(.nowPlaying))
            } else {
                try? await RelevantEntities.shared.updateEntities(entities, for: .audio(.nowPlaying))
            }
        }
    }
}
