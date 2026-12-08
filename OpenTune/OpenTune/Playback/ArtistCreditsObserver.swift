import Combine
import OpenTuneCore
import SwiftUI

@MainActor
final class ArtistCreditsObserver: ObservableObject {
    static let shared = ArtistCreditsObserver()

    @Published private(set) var revision = 0
    private var cancellable: AnyCancellable?

    private init() {
        cancellable = NotificationCenter.default.publisher(for: .songArtistCreditsDidChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.revision &+= 1 }
    }

    static func request(_ song: Song, prioritized: Bool = false) {
        guard SongArtistCreditsResolver.isResolvable(song), !SongArtistCredits.shared.isResolved(song.videoId) else { return }
        Task(priority: prioritized ? .userInitiated : .utility) {
            await SongArtistCreditsResolver.shared.enqueue([song], prioritized: prioritized)
        }
    }
}
