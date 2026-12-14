import AppIntents
import SwiftUI
import WidgetKit

struct SCControlStateValueProvider: ControlValueProvider {
    let action: SCToggleAction

    var previewValue: Bool { false }

    func currentValue() async throws -> Bool {
        SCControlStateManager.shared.toggleValue(for: action)
    }
}

@available(iOS 27.0, *)
struct SCConfiguredActionProvider: AppIntentControlValueProvider {
    struct Value: Sendable {
        var action: SCControlAction
    }

    func previewValue(configuration: SCControlConfigurationIntent) -> Value {
        Value(action: configuration.action)
    }

    func currentValue(configuration: SCControlConfigurationIntent) async throws -> Value {
        Value(action: configuration.action)
    }
}

@available(iOS 27.0, *)
struct SCPlayPauseControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.playPause"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: SCSystemControlIntent(action: .playPause)) {
                Label("Play / Pause", systemImage: "playpause.fill")
            }
        }
        .displayName("Play / Pause")
        .description("Plays or pauses Listenify.")
    }
}

@available(iOS 27.0, *)
struct SCNextSongControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.nextSong"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: SCSystemControlIntent(action: .nextSong)) {
                Label("Next Song", systemImage: "forward.end.fill")
            }
        }
        .displayName("Next Song")
        .description("Skips to the next song in Listenify.")
    }
}

@available(iOS 27.0, *)
struct SCPreviousSongControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.previousSong"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: SCSystemControlIntent(action: .previousSong)) {
                Label("Previous Song", systemImage: "backward.end.fill")
            }
        }
        .displayName("Previous Song")
        .description("Returns to the previous song in Listenify.")
    }
}

@available(iOS 27.0, *)
struct SCNowPlayingControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.nowPlaying"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: SCNavigationControlIntent(target: .nowPlaying)) {
                Label("Now Playing", systemImage: "play.rectangle")
            }
        }
        .displayName("Now Playing")
        .description("Opens Listenify Now Playing.")
    }
}

@available(iOS 27.0, *)
struct SCShuffleToggleControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.shuffleToggle"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind, provider: SCControlStateValueProvider(action: .shuffle)) { isOn in
            ControlWidgetToggle(isOn: isOn, action: SCSetControlValueIntent(action: .shuffle)) {
                Label("Shuffle", systemImage: "shuffle")
            } valueLabel: { on in
                Label(on ? "On" : "Off", systemImage: "shuffle")
            }
        }
        .displayName("Shuffle")
        .description("Toggles Listenify shuffle.")
    }
}

@available(iOS 27.0, *)
struct SCCleanMusicToggleControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.cleanMusicToggle"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind, provider: SCControlStateValueProvider(action: .cleanMusic)) { isOn in
            ControlWidgetToggle(isOn: isOn, action: SCSetControlValueIntent(action: .cleanMusic)) {
                Label("Clean Music", systemImage: "eye.slash")
            } valueLabel: { on in
                Label(on ? "On" : "Off", systemImage: "eye.slash")
            }
        }
        .displayName("Clean Music")
        .description("Toggles the real Clean Music engine.")
    }
}

@available(iOS 27.0, *)
struct SCSingToggleControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.singToggle"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind, provider: SCControlStateValueProvider(action: .singMode)) { isOn in
            ControlWidgetToggle(isOn: isOn, action: SCSetControlValueIntent(action: .singMode)) {
                Label("Sing", systemImage: "music.mic")
            } valueLabel: { on in
                Label(on ? "On" : "Off", systemImage: "music.mic")
            }
        }
        .displayName("Sing")
        .description("Activates or exits Sing for the current song.")
    }
}

@available(iOS 27.0, *)
struct SCAutoMixToggleControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.autoMixToggle"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind, provider: SCControlStateValueProvider(action: .transitionStudio)) { isOn in
            ControlWidgetToggle(isOn: isOn, action: SCSetControlValueIntent(action: .transitionStudio)) {
                Label("AutoMix", systemImage: "arrow.triangle.merge")
            } valueLabel: { on in
                Label(on ? "On" : "Off", systemImage: "arrow.triangle.merge")
            }
        }
        .displayName("AutoMix")
        .description("Toggles automatic Listenify transitions.")
    }
}

@available(iOS 27.0, *)
struct SCConfigurableActionControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.configuredAction"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: Self.kind, provider: SCConfiguredActionProvider()) { value in
            ControlWidgetButton(action: SCSystemControlIntent(action: value.action)) {
                Label(value.action.displayTitle, systemImage: value.action.systemImage)
            }
        }
        .displayName("Listenify Action")
        .description("Runs a configurable Listenify action.")
        .promptsForUserConfiguration()
    }
}

@available(iOS 27.0, *)
struct SCNavigationControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.navigation"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: Self.kind, intent: SCNavigationConfigurationIntent.self) { configuration in
            ControlWidgetButton(action: SCNavigationControlIntent(target: configuration.target)) {
                Label(configuration.target.title, systemImage: configuration.target.systemImage)
            }
        }
        .displayName("Open Listenify")
        .description("Opens a configurable Listenify screen.")
        .promptsForUserConfiguration()
    }
}

@available(iOS 27.0, *)
struct SCPlaylistControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.playlist"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: Self.kind, intent: SCPlaylistConfigurationIntent.self) { configuration in
            ControlWidgetButton(action: SCPlaylistControlIntent(playlist: configuration.playlist, operation: configuration.operation)) {
                Label(
                    configuration.playlist.map { "\(configuration.operation.title) \($0.title)" } ?? "Choose Playlist",
                    systemImage: configuration.operation.systemImage
                )
            }
        }
        .displayName("Playlist Control")
        .description("Plays, shuffles or updates a selected playlist.")
        .promptsForUserConfiguration()
    }
}

@available(iOS 27.0, *)
struct SCArtistControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.artist"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: Self.kind, intent: SCArtistConfigurationIntent.self) { configuration in
            ControlWidgetButton(action: SCArtistControlIntent(artist: configuration.artist)) {
                Label(configuration.artist?.title ?? "Choose Artist", systemImage: "music.microphone")
            }
        }
        .displayName("Play Artist")
        .description("Plays a selected artist.")
        .promptsForUserConfiguration()
    }
}

@available(iOS 27.0, *)
struct SCAlbumControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.album"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: Self.kind, intent: SCAlbumConfigurationIntent.self) { configuration in
            ControlWidgetButton(action: SCAlbumControlIntent(album: configuration.album)) {
                Label(configuration.album?.title ?? "Choose Album", systemImage: "square.stack")
            }
        }
        .displayName("Play Album")
        .description("Plays a selected album.")
        .promptsForUserConfiguration()
    }
}

@available(iOS 27.0, *)
struct SCDJModeControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.djMode"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: Self.kind, intent: SCDJModeConfigurationIntent.self) { configuration in
            ControlWidgetButton(action: SCDJModeControlIntent(mode: configuration.mode)) {
                Label("DJ: \(configuration.mode.title)", systemImage: "dot.radiowaves.left.and.right")
            }
        }
        .displayName("Start DJ")
        .description("Starts Listenify DJ in a selected mode.")
        .promptsForUserConfiguration()
    }
}

@available(iOS 27.0, *)
struct SCRadioStationControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.radioStation"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: Self.kind, intent: SCRadioStationConfigurationIntent.self) { configuration in
            ControlWidgetButton(action: SCRadioStationControlIntent(station: configuration.station)) {
                Label(configuration.station?.title ?? "Choose Station", systemImage: "dot.radiowaves.left.and.right")
            }
        }
        .displayName("Internet Radio")
        .description("Starts a selected Internet Radio station.")
        .promptsForUserConfiguration()
    }
}

@available(iOS 27.0, *)
struct SCSleepTimerControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.sleepTimer"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: Self.kind, intent: SCSleepTimerConfigurationIntent.self) { configuration in
            ControlWidgetButton(action: SCSleepTimerControlIntent(duration: configuration.duration)) {
                Label("Sleep: \(configuration.duration.title)", systemImage: "moon.zzz.fill")
            }
        }
        .displayName("Sleep Timer")
        .description("Starts a selected Listenify sleep timer.")
        .promptsForUserConfiguration()
    }
}

@available(iOS 27.0, *)
struct SCAudioEffectControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.audioEffect"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: Self.kind, intent: SCAudioEffectConfigurationIntent.self) { configuration in
            ControlWidgetButton(action: SCAudioEffectControlIntent(effect: configuration.effect)) {
                Label(configuration.effect.title, systemImage: configuration.effect.systemImage)
            }
        }
        .displayName("Audio Effect")
        .description("Toggles a selected Listenify audio setting.")
        .promptsForUserConfiguration()
    }
}


@available(iOS 27.0, *)
struct SCSeekBackwardControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.seekBackward15"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: SCSystemControlIntent(action: .seekBackward15)) {
                Label("Back 15 Seconds", systemImage: "gobackward.15")
            }
        }
        .displayName("Back 15 Seconds")
        .description("Moves the current Listenify song back by 15 seconds.")
    }
}

@available(iOS 27.0, *)
struct SCSeekForwardControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.seekForward15"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: SCSystemControlIntent(action: .seekForward15)) {
                Label("Forward 15 Seconds", systemImage: "goforward.15")
            }
        }
        .displayName("Forward 15 Seconds")
        .description("Moves the current Listenify song forward by 15 seconds.")
    }
}

@available(iOS 27.0, *)
struct SCStopPlaybackControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.stopPlayback"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: SCSystemControlIntent(action: .stopPlayback)) {
                Label("Stop Playback", systemImage: "stop.fill")
            }
        }
        .displayName("Stop Playback")
        .description("Stops Listenify playback and clears any sleep timer.")
    }
}

@available(iOS 27.0, *)
struct SCFavoriteCurrentControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.favoriteCurrent"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: SCSystemControlIntent(action: .toggleFavoriteCurrentSong)) {
                Label("Favorite", systemImage: "heart.circle.fill")
            }
        }
        .displayName("Favorite Current Song")
        .description("Favorites or unfavorites the current Listenify song.")
    }
}

@available(iOS 27.0, *)
struct SCIntelligentShuffleControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.intelligentShuffle"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: SCSystemControlIntent(action: .intelligentShuffle)) {
                Label("Smart Shuffle", systemImage: "wand.and.stars")
            }
        }
        .displayName("Smart Shuffle")
        .description("Turns Listenify Intelligent Shuffle on or off.")
    }
}

@available(iOS 27.0, *)
struct SCSpeedUpControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.speedUp"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: SCSystemControlIntent(action: .increasePlaybackSpeed)) {
                Label("Speed Up", systemImage: "gauge.with.needle.fill")
            }
        }
        .displayName("Speed Up Playback")
        .description("Raises the real Listenify playback speed by one step.")
    }
}

@available(iOS 27.0, *)
struct SCSlowDownControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.slowDown"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: SCSystemControlIntent(action: .decreasePlaybackSpeed)) {
                Label("Slow Down", systemImage: "gauge.with.needle")
            }
        }
        .displayName("Slow Down Playback")
        .description("Lowers the real Listenify playback speed by one step.")
    }
}

@available(iOS 27.0, *)
struct SCResetSpeedControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.resetSpeed"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: SCSystemControlIntent(action: .resetPlaybackSpeed)) {
                Label("Normal Speed", systemImage: "speedometer")
            }
        }
        .displayName("Reset Playback Speed")
        .description("Returns Listenify playback speed to normal.")
    }
}

@available(iOS 27.0, *)
struct SCPlayAllSongsControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.playAllSongs"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: SCSystemControlIntent(action: .playAllSongs)) {
                Label("All Songs", systemImage: "books.vertical.fill")
            }
        }
        .displayName("Play All Songs")
        .description("Starts every song in the Listenify library.")
    }
}

@available(iOS 27.0, *)
struct SCPlaybackModeControl: ControlWidget {
    static let kind = "com.opentune.ios.controls.playbackMode"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: Self.kind, intent: SCPlaybackModeConfigurationIntent.self) { configuration in
            ControlWidgetButton(action: SCPlaybackModeControlIntent(mode: configuration.mode)) {
                Label(configuration.mode.title, systemImage: configuration.mode.systemImage)
            }
        }
        .displayName("Playback Mode")
        .description("Applies shuffle, repeat or Intelligent Shuffle.")
        .promptsForUserConfiguration()
    }
}
