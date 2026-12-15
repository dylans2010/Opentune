import SwiftUI
import WidgetKit

@main
struct OpenTuneWidgetsBundle: WidgetBundle {
    var body: some Widget {
        LyricsLiveActivityWidget()
        TranslationLiveActivityWidget()
        STNWidget()
        NowPlayingWidget()
        UpNextWidget()
        RecentlyPlayedWidget()
        QuickActionsWidget()
        ListeningStatsWidget()
        TopTrackWidget()
        FavoritesWidget()
        DownloadsWidget()
        DJWidget()
        StreakWidget()
        SurpriseWidget()
        SearchWidget()
        if #available(iOS 27.0, *) {
            SCPlayPauseControl()
            SCNextSongControl()
            SCPreviousSongControl()
            SCSeekBackwardControl()
            SCSeekForwardControl()
            SCStopPlaybackControl()
            SCFavoriteCurrentControl()
            SCIntelligentShuffleControl()
            SCSpeedUpControl()
            SCSlowDownControl()
            SCResetSpeedControl()
            SCPlayAllSongsControl()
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
