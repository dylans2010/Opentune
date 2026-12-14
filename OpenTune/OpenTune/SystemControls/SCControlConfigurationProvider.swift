import Combine
import Foundation
import OpenTuneCore

@MainActor
final class SCControlConfigurationProvider {
    static let shared = SCControlConfigurationProvider()

    private var cancellables: Set<AnyCancellable> = []
    private weak var player: Player?
    private weak var library: Library?
    private weak var siri: SiriManager?
    private var isAttached = false

    private init() {}

    func attach(player: Player, library: Library, siri: SiriManager) {
        self.player = player
        self.library = library
        self.siri = siri
        guard !isAttached else {
            writeSnapshot()
            return
        }
        isAttached = true

        library.objectWillChange
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.writeSnapshot() }
            .store(in: &cancellables)

        player.objectWillChange
            .debounce(for: .milliseconds(900), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.writeSnapshot() }
            .store(in: &cancellables)

        RadioPlaybackManager.shared.objectWillChange
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.writeSnapshot() }
            .store(in: &cancellables)

        Task { @MainActor in
            await RadioPlaybackManager.shared.refreshUserData()
            writeSnapshot()
        }
        writeSnapshot()
    }

    func writeSnapshot() {
        guard let player, let library, let siri else { return }

        let playlists = library.playlists
            .sorted { ($0.isPinned ? 1 : 0, $0.updatedAt) > ($1.isPinned ? 1 : 0, $1.updatedAt) }
            .prefix(50)
            .map { playlist in
                SCControlOption(
                    id: playlist.id,
                    title: playlist.name,
                    subtitle: String(localized: "\(playlist.songs.count) songs"),
                    imageName: "music.note.list"
                )
            }

        let artists = siri.resolver.artists(limit: 50).map { artist in
            SCControlOption(
                id: artist.key,
                title: artist.name,
                subtitle: String(localized: "\(artist.songs.count) songs"),
                imageName: "music.microphone"
            )
        }

        let albums = siri.resolver.albums(limit: 50).map { album in
            SCControlOption(
                id: album.key,
                title: album.title,
                subtitle: "\(album.artist) · \(String(localized: "\(album.songs.count) songs"))",
                imageName: "square.stack"
            )
        }

        let radio = RadioPlaybackManager.shared
        var seenStations = Set<String>()
        let stations = (radio.favorites + radio.recentlyPlayed.map(\.station) + [radio.station].compactMap { $0 })
            .filter { seenStations.insert($0.id).inserted }
            .prefix(50)
            .map { station in
                SCControlOption(
                    id: station.id,
                    title: station.name,
                    subtitle: [station.country, station.tags.prefix(2).joined(separator: ", ")]
                        .filter { !$0.isEmpty }
                        .joined(separator: " · "),
                    imageName: "dot.radiowaves.left.and.right",
                    streamURLString: station.streamURL.absoluteString
                )
            }

        let toggleStates: [String: Bool] = [
            SCToggleAction.shuffle.rawValue: player.shuffled,
            SCToggleAction.cleanMusic.rawValue: CleanMusicEngine.shared.configuration.enabled,
            SCToggleAction.singMode.rawValue: player.singStemsActive || Player.singUserEnabled,
            SCToggleAction.transitionStudio.rawValue: player.transitionProfile.automatic,
        ]

        SCControlStateManager.shared.writeSnapshot(SCControlConfigurationSnapshot(
            playlists: Array(playlists),
            artists: artists,
            albums: albums,
            radioStations: Array(stations),
            toggleStates: toggleStates,
            updatedAt: Date()
        ))
        SCControlRefreshManager.shared.reloadControls()
    }
}
