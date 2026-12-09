import AppIntents
import Foundation

enum SiriError: Error, Equatable, CustomLocalizedStringResourceConvertible {
    case emptyFavorites, emptyLibrary, playlistMissing, emptyPlaylist, songMissing
    case playbackUnavailable, nothingPlaying, radioUnavailable, invalidMinutes
    case featureUnavailable(String)
    case songNotInPlaylist(song: String, playlist: String)
    case albumMissing, artistMissing, emptyCollection(String)
    case invalidPosition, invalidName, duplicateRequest
    case queueEmpty, songNotInQueue, nothingToUndo
    case noDownloads, alreadyDownloaded(String), downloadMissing, videoNotDownloadable
    case noRecommendations, noStatistics, historyOff
    case djInactive, noExplanation, djVoiceUnavailable
    case stationMissing, stationsUnavailable, radioInactive
    case lyricsUnavailable, singUnavailable(String)
    case presetMissing, mixMissing, folderMissing
    case offline, signInRequired, needsForeground
    case generationFailed, nothingMatched(String)
    case servicesUnavailable
    case appMessage(String)
    case stillPreparing(String)
    case workflowFailed(String), workflowTimedOut(String)
    case routineMissing, invalidRoutineName

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .emptyFavorites: "You have no liked songs in Listenify. Like a song first."
        case .emptyLibrary: "Your Listenify library and queue are empty. Add music first."
        case .playlistMissing: "That playlist is no longer in Listenify. Choose another playlist."
        case .emptyPlaylist: "That playlist has no songs. Add a song first."
        case .songMissing: "That song is no longer in your Listenify library. Choose another song."
        case .playbackUnavailable: "Listenify couldn't start playback. Open the app and try again."
        case .nothingPlaying: "Nothing is loaded in Listenify. Play a song first."
        case .radioUnavailable: "Listenify couldn't load related songs. Check your connection and try again."
        case .invalidMinutes: "Use zero to turn off the sleep timer, or a positive number of minutes."
        case let .featureUnavailable(name): "\(name) isn't available in this version of Listenify."
        case let .songNotInPlaylist(song, playlist): "\(song) isn't in your \(playlist) playlist, so nothing was played."
        case .albumMissing: "That album has no songs in your Listenify library any more."
        case .artistMissing: "That artist has no songs in your Listenify library any more."
        case let .emptyCollection(name): "\(name) is empty in Listenify right now."
        case .invalidPosition: "That position is outside the current song."
        case .invalidName: "Give the playlist a name with at least one character."
        case .duplicateRequest: "Listenify is already working on that request."
        case .queueEmpty: "Nothing is queued in Listenify."
        case .songNotInQueue: "That song isn't in the upcoming queue."
        case .nothingToUndo: "There is no earlier queue to restore."
        case .noDownloads: "You have no downloaded music in Listenify."
        case let .alreadyDownloaded(title): "\(title) is already downloaded."
        case .downloadMissing: "That song isn't downloaded or downloading."
        case .videoNotDownloadable: "Files imported into Listenify are already stored on this device."
        case .noRecommendations: "Listenify has no recommendations yet. Listen to a few songs first."
        case .noStatistics: "Listenify has no listening recorded for that period."
        case .historyOff: "Listening history is turned off in Listenify's privacy settings."
        case .djInactive: "The Listenify DJ isn't running. Start a DJ session first."
        case .noExplanation: "Listenify has no recommendation reason recorded for this song."
        case .djVoiceUnavailable: "DJ Voice isn't set up. Open DJ Voice in Listenify's settings first."
        case .stationMissing: "That station is no longer available in Listenify."
        case .stationsUnavailable: "Listenify couldn't load radio stations. Check your connection and try again."
        case .radioInactive: "No radio station is playing in Listenify."
        case .lyricsUnavailable: "Listenify has no lyrics for this song."
        case let .singUnavailable(reason): "Sing isn't available for this song. \(reason)"
        case .presetMissing: "That equalizer preset no longer exists in Listenify."
        case .mixMissing: "That mix is no longer available. Open Listenify to refresh your mixes."
        case .folderMissing: "That playlist folder no longer exists in Listenify."
        case .offline: "Listenify needs an internet connection for that."
        case .signInRequired: "Sign in to your Listenify account in the app first."
        case .needsForeground: "Open Listenify to finish that."
        case .generationFailed: "Listenify couldn't find enough real songs for that description. Try describing it differently."
        case let .nothingMatched(what): "Listenify found nothing matching \(what)."
        case .servicesUnavailable: "Listenify is still starting. Try again in a moment."
        case let .appMessage(message): "\(message)"
        case let .stillPreparing(what): "Listenify is still preparing \(what). It will start when it's ready."
        case let .workflowFailed(step): "The workflow failed at \(step). Reversible changes were undone."
        case let .workflowTimedOut(name): "The \(name) workflow took too long and was stopped."
        case .routineMissing: "That music routine is no longer in Listenify. Choose another routine."
        case .invalidRoutineName: "Use a non-empty music routine name."
        }
    }

    /// Stable, value-free name recorded by diagnostics.
    var diagnosticCode: String {
        let text = String(describing: self)
        return String(text.prefix { $0 != "(" })
    }
}
