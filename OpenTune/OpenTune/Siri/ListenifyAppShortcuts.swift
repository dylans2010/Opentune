import AppIntents
import Foundation

/// Listenify's App Shortcuts: spoken phrases, Spotlight tiles and Action button entries that work
/// without any setup. The system allows at most ten per app, so these are the most-used actions;
/// every other App Intent stays available in the Shortcuts app and, on iOS 27.3, to Siri as tools
/// and Apple audio schemas.
///
/// Phrases are a contract with people's habits: the playlist, search, shuffle and favorites
/// shortcuts keep their original phrases on every OS. The other six need iOS 27.3. The result
/// builder supports `if #available` but not `else`, so there is one list rather than two.
struct ListenifyAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PlayPlaylistIntent(),
            phrases: [
                "Play \(\.$playlist) in \(.applicationName)",
                "Play my \(\.$playlist) playlist in \(.applicationName)",
                "Play a playlist in \(.applicationName)",
                "Play music in \(.applicationName)"
            ],
            shortTitle: "Play Music",
            systemImageName: "music.note.list"
        )
        AppShortcut(
            intent: SearchLibraryIntent(),
            phrases: [
                "Search in \(.applicationName)",
                "Search \(.applicationName)",
                "Search music in \(.applicationName)"
            ],
            shortTitle: "Search Music",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: StartShuffleIntent(),
            phrases: [
                "Shuffle my music in \(.applicationName)",
                "Shuffle library in \(.applicationName)"
            ],
            shortTitle: "Shuffle Music",
            systemImageName: "shuffle"
        )
        AppShortcut(
            intent: PlayFavoritesIntent(),
            phrases: [
                "Play my favorites in \(.applicationName)",
                "Play liked songs in \(.applicationName)"
            ],
            shortTitle: "Play Favorites",
            systemImageName: "heart.fill"
        )
        if #available(iOS 27.3, *) {
            AppShortcut(
                intent: StartListenifyDJIntent(),
                phrases: [
                    "Start the DJ in \(.applicationName)",
                    "Start a DJ session in \(.applicationName)",
                    "Start a \(\.$mode) DJ session in \(.applicationName)"
                ],
                shortTitle: "Start DJ",
                systemImageName: "sparkles"
            )
            AppShortcut(
                intent: PlayListenifyLibraryCollectionIntent(),
                phrases: [
                    "Play my \(\.$collection) in \(.applicationName)",
                    "Play \(\.$collection) in \(.applicationName)",
                    "Play downloaded music in \(.applicationName)"
                ],
                shortTitle: "Play Downloads",
                systemImageName: "arrow.down.circle.fill"
            )
            AppShortcut(
                intent: CreateListenifyPlaylistIntent(),
                phrases: [
                    "Create a playlist in \(.applicationName)",
                    "Make a new playlist in \(.applicationName)"
                ],
                shortTitle: "Create Playlist",
                systemImageName: "plus.rectangle.on.rectangle"
            )
            AppShortcut(
                intent: AddCurrentSongToListenifyPlaylistIntent(),
                phrases: [
                    "Add this song to \(\.$playlist) in \(.applicationName)",
                    "Add this song to my \(\.$playlist) playlist in \(.applicationName)",
                    "Add the current song to a playlist in \(.applicationName)"
                ],
                shortTitle: "Add Song to Playlist",
                systemImageName: "text.badge.plus"
            )
            AppShortcut(
                intent: OpenListenifyRewindIntent(),
                phrases: [
                    "Open Rewind in \(.applicationName)",
                    "Show my \(.applicationName) Rewind"
                ],
                shortTitle: "Open Rewind",
                systemImageName: "clock.arrow.circlepath"
            )
            AppShortcut(
                intent: PlayListenifyRecommendationsIntent(),
                phrases: [
                    "Discover new music in \(.applicationName)",
                    "Recommend music in \(.applicationName)",
                    "Play \(\.$kind) recommendations in \(.applicationName)"
                ],
                shortTitle: "Discover Music",
                systemImageName: "wand.and.stars"
            )
        }
    }

    /// Intent type names that have an App Shortcut on this OS. The directory reads this.
    static var intentIdentifiers: Set<String> {
        var result: Set<String> = ["PlayPlaylistIntent", "SearchLibraryIntent", "StartShuffleIntent", "PlayFavoritesIntent"]
        if #available(iOS 27.3, *) {
            result.formUnion([
                "StartListenifyDJIntent", "PlayListenifyLibraryCollectionIntent", "CreateListenifyPlaylistIntent",
                "AddCurrentSongToListenifyPlaylistIntent", "OpenListenifyRewindIntent", "PlayListenifyRecommendationsIntent",
            ])
        }
        return result
    }
}

typealias OpenTuneShortcuts = ListenifyAppShortcuts
