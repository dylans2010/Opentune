import Combine
import OpenTuneCore
import SwiftUI

/// Drives Appearance → Accent Color → Match Songs Color: the accent follows the
/// artwork of whatever is playing and changes with every new song.
///
/// Nothing is read while the preference is off; turning it on re-resolves the
/// song that is already playing.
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

    /// Picks the song that is already playing back up, for when the switch is
    /// turned on after playback started.
    func refresh() {
        resolve(player?.queueState.current?.thumbnailUrl)
    }

    private func resolve(_ artworkURL: String?) {
        task?.cancel()
        guard AccentStore.shared.matchSongColor, let artworkURL else {
            AccentStore.shared.updateSongColor(nil)
            return
        }
        // A cover whose colour is already known is applied in the same run
        // loop, so the accent changes the instant the song does instead of
        // waiting on the next frame's work.
        if let url = Optional(artworkURL).artworkAt(Art.row),
           let known = ArtworkColorExtractor.shared.cachedColor(for: url.absoluteString + "|player-surface") {
            AccentStore.shared.updateSongColor(known)
        }
        task = Task {
            // The average colour of the cover rather than its most vivid pixel:
            // a white sleeve reads as white instead of borrowing one small
            // green logo from the artwork.
            let color = await ArtworkColorExtractor.shared.surfaceColor(forArtwork: artworkURL)
            guard !Task.isCancelled else { return }
            AccentStore.shared.updateSongColor(color)
        }
    }
}
