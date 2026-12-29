import Foundation

/// Keeps the widget extension's shared snapshot in step with the watch app's
/// real library and playback state.
@MainActor
enum LWWidgetBridge {
    static func update(app: LWAppCoordinator) {
        let track = app.playback.snapshot?.track
        LWWidgetSharedStore.write(
            songCount: app.library.tracks.count,
            playlistCount: app.library.playlists.count,
            title: track?.title ?? "",
            artist: track?.artist ?? "",
            isPlaying: app.playback.isPlaying
        )
    }
}
