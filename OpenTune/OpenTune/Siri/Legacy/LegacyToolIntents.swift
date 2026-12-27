import AppIntents
import Foundation

@available(iOS 27.3, *)
@AppIntent(.tool)
struct GetListenifyPlaybackIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Read Listenify Playback Status"
    static let description: IntentDescription? = IntentDescription(
        "Returns what is loaded in Listenify right now: the song with its artist and album, whether it is playing or paused, elapsed and remaining time, where playback started from, the shuffle and repeat modes, how many songs are up next, or the radio station that is playing. Read-only: it does not start playback or identify audio from the microphone.",
        categoryName: "Playback",
        searchKeywords: ["what's playing", "what song is this", "current song", "who sings this", "time left", "which album"]
    )
    static let supportedModes: IntentModes = .background

    @Dependency private var siriManager: SiriManager

    func perform() async throws -> some ReturnsValue<ListenifyNowPlaying> & ProvidesDialog {
        let (info, text) = try await siriManager.run(Self.catalog.id) { ($0.nowPlaying(), $0.playbackDescription()) }
        return .result(value: info, dialog: "\(text)")
    }

    static let catalog = SiriActionDescriptor(
        GetListenifyPlaybackIntent.self, .playback, "waveform",
        examples: [
            "What is playing in Listenify?",
            "Who is this artist in Listenify?",
            "What album is this from in Listenify?",
            "How much time is left on this song in Listenify?",
        ],
        content: ["The song or radio station playing now"],
        keywords: ["now playing", "current song", "artist", "album", "remaining"],
        preview: .nowPlayingStatus
    )
}

@available(iOS 27.3, *)
@AppIntent(.tool)
struct GetListenifySleepTimerIntent: SiriCataloguedIntent {
    static let title: LocalizedStringResource = "Read Listenify Sleep Timer Status"
    static let description: IntentDescription? = IntentDescription(
        "Returns whether Listenify will stop at the end of the song, after a number of minutes, or has no active sleep timer. This reads Listenify's playback timer, not a system clock timer.",
        categoryName: "Playback"
    )
    static let supportedModes: IntentModes = .background

    @Dependency private var siriManager: SiriManager

    func perform() async throws -> some ReturnsValue<String> {
        .result(value: try await siriManager.run(Self.catalog.id) { $0.sleepTimerDescription() })
    }

    static let catalog = SiriActionDescriptor(
        GetListenifySleepTimerIntent.self, .playback, "moon.zzz.fill",
        examples: ["Is a sleep timer set in Listenify?", "When will Listenify stop playing?"],
        features: [.sleepTimer],
        keywords: ["sleep timer", "stop"],
        preview: .sleepTimerStatus
    )
}
