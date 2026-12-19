import Combine
import OpenTuneCore
import SwiftUI

@MainActor
final class SongColorAccent {
    static let shared = SongColorAccent()

    private weak var player: Player?
    private var cancellable: AnyCancellable?
    private var task: Task<Void, Never>?

    private init() {}

    func start(with player: Player) {
        self.player = player
        guard cancellable == nil else { return }
        cancellable = player.$queueState
            .map { $0.current?.thumbnailUrl }
            .removeDuplicates()
            .sink { [weak self] artworkURL in
                Task { @MainActor in self?.resolve(artworkURL) }
            }
    }

    func refresh() {
        resolve(player?.queueState.current?.thumbnailUrl)
    }

    private func resolve(_ artworkURL: String?) {
        task?.cancel()
        guard AccentStore.shared.matchSongColor, let artworkURL else {
            AccentStore.shared.updateSongColor(nil)
            return
        }
        if let url = Optional(artworkURL).artworkAt(Art.row),
           let known = ArtworkColorExtractor.shared.cachedColor(for: url.absoluteString + "|player-surface") {
            AccentStore.shared.updateSongColor(known)
        }
        task = Task {
            let color = await ArtworkColorExtractor.shared.surfaceColor(forArtwork: artworkURL)
            guard !Task.isCancelled else { return }
            AccentStore.shared.updateSongColor(color)
        }
    }
}
