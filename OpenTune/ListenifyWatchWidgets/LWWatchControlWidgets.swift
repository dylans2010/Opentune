import AppIntents
import SwiftUI
import WidgetKit

/// Native Control Center controls that the wearer adds directly on Apple Watch.
@available(watchOS 26.0, *)
struct LWPlayPauseControl: ControlWidget {
    static let kind = LWWatchControlKind.playPause

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: LWWidgetCommandIntent(command: .playPause)) {
                Label("Play / Pause", systemImage: "playpause.fill")
            }
        }
        .displayName("Play / Pause")
        .description("Plays or pauses Listenify on Apple Watch.")
    }
}

@available(watchOS 26.0, *)
struct LWNextTrackControl: ControlWidget {
    static let kind = LWWatchControlKind.nextTrack

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: LWWidgetCommandIntent(command: .nextTrack)) {
                Label("Next Song", systemImage: "forward.end.fill")
            }
        }
        .displayName("Next Song")
        .description("Skips to the next song on Apple Watch.")
    }
}

@available(watchOS 26.0, *)
struct LWPreviousTrackControl: ControlWidget {
    static let kind = LWWatchControlKind.previousTrack

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: LWWidgetCommandIntent(command: .previousTrack)) {
                Label("Previous Song", systemImage: "backward.end.fill")
            }
        }
        .displayName("Previous Song")
        .description("Returns to the previous song on Apple Watch.")
    }
}

@available(watchOS 26.0, *)
struct LWShuffleControl: ControlWidget {
    static let kind = LWWatchControlKind.shuffle

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: LWWidgetCommandIntent(command: .toggleShuffle)) {
                Label("Shuffle", systemImage: "shuffle")
            }
        }
        .displayName("Shuffle")
        .description("Turns Listenify shuffle on or off on Apple Watch.")
    }
}

@available(watchOS 26.0, *)
struct LWPlayLibraryControl: ControlWidget {
    static let kind = LWWatchControlKind.playLibrary

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: LWWidgetCommandIntent(command: .playLibrary)) {
                Label("Play Library", systemImage: "play.circle.fill")
            }
        }
        .displayName("Play Library")
        .description("Plays your synced library on Apple Watch.")
    }
}

@available(watchOS 26.0, *)
struct LWShuffleLibraryControl: ControlWidget {
    static let kind = LWWatchControlKind.shuffleLibrary

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: LWWidgetCommandIntent(command: .shuffleLibrary)) {
                Label("Shuffle Library", systemImage: "shuffle")
            }
        }
        .displayName("Shuffle Library")
        .description("Shuffles your synced library on Apple Watch.")
    }
}

@available(watchOS 26.0, *)
struct LWNowPlayingControl: ControlWidget {
    static let kind = LWWatchControlKind.nowPlaying

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: LWWidgetNavigationIntent(destination: .nowPlaying)) {
                Label("Now Playing", systemImage: "play.rectangle")
            }
        }
        .displayName("Now Playing")
        .description("Opens Now Playing on Apple Watch.")
    }
}

@available(watchOS 26.0, *)
struct LWSearchControl: ControlWidget {
    static let kind = LWWatchControlKind.search

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: LWWidgetNavigationIntent(destination: .search)) {
                Label("Search", systemImage: "magnifyingglass")
            }
        }
        .displayName("Search")
        .description("Opens Search on Apple Watch.")
    }
}
