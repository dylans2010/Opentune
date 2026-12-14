import SwiftUI
import WidgetKit

@main
struct OpenTuneWidgetsBundle: WidgetBundle {
    var body: some Widget {
        LyricsLiveActivityWidget()
        if #available(iOS 27.0, *) {
            SCPlayPauseControl()
            SCNextSongControl()
            SCPreviousSongControl()
            SCShuffleToggleControl()
            SCCleanMusicToggleControl()
            SCSingToggleControl()
            SCAutoMixToggleControl()
            SCNowPlayingControl()
            SCConfigurableActionControl()
            SCNavigationControl()
            SCPlaylistControl()
            SCArtistControl()
            SCAlbumControl()
            SCDJModeControl()
            SCRadioStationControl()
            SCSleepTimerControl()
            SCAudioEffectControl()
            SCPlaybackModeControl()
        }
    }
}
